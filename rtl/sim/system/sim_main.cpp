// The Minimig full-system simulation's driver: the clocks (clk_114 and
// clk_sys, 4:1, through pll_sim.sv), Main's side of the HPS bus (hps_io and
// hps_ext take the commands as Main's spi_uio_cmd sends them), the SDRAM
// loaded with a test ROM at $F80000 (and optionally an Action Replay image at
// $A80000, as Main's UploadActionReplay puts it there), and the test
// programs' mailbox: the CPU's chip bus writes to $F00000 (nothing decodes
// it):
//   +0  result: $600D0000+n pass, $BAD00000+n fail (ends the run)
//   +4  a character      +8  a long word, printed in hex
//   +12 a time mark n; mark 4 presses the freeze key (Help, $5F) as Main
//       sends a key (UIO_KEYBOARD)
//
//   Vtb_top --rom FILE [--ar FILE | --hrt FILE] [--cpu N] [--ms T]
//           [--quiet] [--bustrace] [--readtrace N]
//     --cpu: Main's CPU byte (0 the 68000, fx68k; 3 the 68020, TG68K)
//     --ar:  the Action Replay at $A80000 (status bit 55, memory bit 6: the
//            cartridge)
//     --hrt: HRTmon at $A10000 (memory bit 6)
//     --hdf: RDB disk image; guest writes stay in memory
//     --ide-overlay: records of a little-endian 32-bit LBA and 512 sector bytes
//     --workbench-key-ms: send Right Amiga+E at the specified simulated time
//     --rtg-frame: save the final 24-bit BGR RTG framebuffer as a PPM image

#include "Vtb_top.h"
#include "Vtb_top___024root.h"
#include "verilated.h"
#include "svdpi.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>
#include <string>
#include <array>
#include <map>
#include <algorithm>

extern "C" void sdram_poke16(unsigned int waddr, unsigned int data);
extern "C" unsigned int sdram_peek16(unsigned int waddr);
extern "C" unsigned long long ddr_peek64(unsigned int waddr);

static Vtb_top *top;
static uint64_t halfstep = 0;           // clk_114 half periods
static const double CLK114_HZ = 113.5e6;
static double sim_ms() { return halfstep / (2.0 * CLK114_HZ) * 1000.0; }

struct Mailbox {
	uint16_t hi = 0;
	int result = -1;
} mbox;

static bool key_pending = false;
static bool bustrace = false;
static bool disk_boot = false;
static bool disk_mailbox = false;
static int readtrace = 0;
static uint64_t blits = 0;
static uint64_t vbls = 0, interrupts = 0;
static uint64_t ide_accesses = 0, gayle_accesses = 0;
static uint32_t trace_start = 0, trace_end = 0;
static const char *frame_path = nullptr;
static const char *rtg_frame_path = nullptr;
static bool last_fb = false;
static void monitor();

static void capture_video()
{
	static bool old_clk = false, old_vs = false, old_de = false;
	static std::vector<std::vector<uint8_t>> lines;
	bool clk = top->video_clk;
	if (clk && !old_clk && top->video_ce) {
		if (top->video_vs && !old_vs) {
			size_t width = 0;
			for (const auto &line : lines) width = std::max(width, line.size() / 3);
			if (width >= 100 && lines.size() >= 100) {
				FILE *f = fopen(frame_path, "wb");
				if (!f) { perror(frame_path); exit(2); }
				fprintf(f, "P6\n%zu %zu\n255\n", width, lines.size());
				for (const auto &line : lines) {
					fwrite(line.data(), 1, line.size(), f);
					for (size_t n = line.size() / 3; n < width; n++)
						fwrite("\0\0\0", 1, 3, f);
				}
				if (fclose(f)) { perror(frame_path); exit(2); }
			}
			lines.clear();
		}
		old_vs = top->video_vs;
		if (top->video_de) {
			if (!old_de) lines.emplace_back();
			if (!lines.empty()) {
				lines.back().push_back(top->video_r);
				lines.back().push_back(top->video_g);
				lines.back().push_back(top->video_b);
			}
		}
		old_de = top->video_de;
	}
	old_clk = clk;
}

static bool capture_rtg()
{
	auto *r = top->rootp;
	unsigned format = r->tb_top__DOT__emu__DOT__fastchip__DOT__rtg__DOT__format;
	unsigned base = r->tb_top__DOT__emu__DOT__fastchip__DOT__rtg__DOT__base;
	unsigned stride = r->tb_top__DOT__emu__DOT__fastchip__DOT__rtg__DOT__stride;
	unsigned width = top->dbg_fb_width, height = top->dbg_fb_height;
	if (!top->dbg_fb_en || format != 21 || !width || !height || stride < width * 3) {
		fprintf(stderr, "[frame] unsupported or inactive RTG framebuffer: enabled=%d format=%u size=%ux%u stride=%u\n",
		        top->dbg_fb_en, format, width, height, stride);
		return false;
	}
	FILE *f = fopen(rtg_frame_path, "wb");
	if (!f) { perror(rtg_frame_path); return false; }
	fprintf(f, "P6\n%u %u\n255\n", width, height);
	svSetScope(svGetScopeFromName("TOP.tb_top.ddr3"));
	for (unsigned y = 0; y < height; y++) {
		std::vector<uint8_t> row(width * 3);
		uint64_t word = 0;
		for (unsigned x = 0; x < width * 3; x++) {
			unsigned addr = base + y * stride + x;
			if (x == 0 || !(addr & 7)) word = ddr_peek64(addr >> 3);
			row[(x / 3) * 3 + 2 - (x % 3)] = word >> ((addr & 7) * 8);
		}
		if (fwrite(row.data(), 1, row.size(), f) != row.size()) {
			perror(rtg_frame_path);
			fclose(f);
			return false;
		}
	}
	if (fclose(f)) { perror(rtg_frame_path); return false; }
	printf("[frame] captured RTG %ux%u to %s\n", width, height, rtg_frame_path);
	return true;
}

// one clk_114 half period; clk_sys rises with every fourth clk_114 rise
static void step_half()
{
	auto *r = top->rootp;
	uint32_t cpu_addr = r->tb_top__DOT__emu__DOT__cpu_wrapper__DOT__cpu_addr_m;
	static uint32_t old_pc = 0;
	if (trace_end && !top->dbg_cpu_state && cpu_addr >= trace_start && cpu_addr < trace_end && cpu_addr != old_pc) {
		printf("[pc] %.6f %08x d0=%08x d1=%08x\n", sim_ms(), cpu_addr,
		       r->tb_top__DOT__emu__DOT__cpu_wrapper__DOT__cpu_inst_p__DOT__regfile[0],
		       r->tb_top__DOT__emu__DOT__cpu_wrapper__DOT__cpu_inst_p__DOT__regfile[1]);
	}
	old_pc = cpu_addr;
	int phase = halfstep % 8;
	r->tb_top__DOT__emu__DOT__pll__DOT__c114 = !(phase & 1);
	r->tb_top__DOT__emu__DOT__pll__DOT__csys = (phase < 4);
	top->clk_50 = (halfstep / 2) & 1;
	top->eval();
	if (frame_path) capture_video();
	halfstep++;
	if (phase == 0) monitor();
}

static void sys_cycles(int n) { for (int i = 0; i < n * 8; i++) step_half(); }

// Main's spi_uio_cmd: io_enable (uio), one strobe per 16-bit word
static void uio_cmd(const std::vector<uint16_t> &w)
{
	top->hps_uio = 1;
	sys_cycles(2);
	for (uint16_t x : w) {
		top->hps_din = x;
		top->hps_strobe = 1;
		sys_cycles(1);
		top->hps_strobe = 0;
		sys_cycles(3);
	}
	top->hps_uio = 0;
	sys_cycles(4);
}

static std::vector<uint16_t> uio_read(const std::vector<uint16_t> &w)
{
	std::vector<uint16_t> result;
	top->hps_uio = 1;
	sys_cycles(2);
	for (uint16_t x : w) {
		top->hps_din = x;
		top->hps_strobe = 1;
		sys_cycles(1);
		top->hps_strobe = 0;
		sys_cycles(3);
		result.push_back(top->hps_dout);
	}
	top->hps_uio = 0;
	sys_cycles(4);
	return result;
}

// IDE management transactions follow Main's UIO_DMA_READ/WRITE protocol.
struct Ide {
	FILE *disk = nullptr;
	uint32_t sectors = 0, heads = 0, spt = 0, lba = 0;
	unsigned count = 0, block = 16, transfer = 0;
	bool reset = false, multi = false, writing = false, write_irq = false;
	uint16_t regs[6] = {};
	std::map<uint32_t, std::array<uint8_t, 512>> changed;

	bool open(const char *path) {
		disk = fopen(path, "rb");
		if (!disk) { perror(path); return false; }
		uint8_t rdb[512];
		if (fread(rdb, 1, sizeof rdb, disk) != sizeof rdb || memcmp(rdb, "RDSK", 4)) {
			fprintf(stderr, "[ide] expected an RDB image\n"); return false;
		}
		auto be32 = [&](int p) {
			return (uint32_t(rdb[p]) << 24) | (uint32_t(rdb[p+1]) << 16) |
			       (uint32_t(rdb[p+2]) << 8) | rdb[p+3];
		};
		spt = be32(68); heads = be32(72);
		if (!heads || heads > 16 || !spt || spt > 255 ||
		    fseek(disk, 0, SEEK_END) || ftell(disk) < 0) {
			fprintf(stderr, "[ide] unsupported image geometry\n"); return false;
		}
		sectors = ftell(disk) / 512;
		printf("[ide] %s: %u sectors, %u heads, %u sectors/track; writes in memory only\n",
		       path, sectors, heads, spt);
		return true;
	}
	bool load_overlay(const char *path) {
		FILE *f = fopen(path, "rb");
		if (!f) { perror(path); return false; }
		uint8_t number[4];
		while (true) {
			size_t n = fread(number, 1, sizeof number, f);
			if (!n && feof(f)) break;
			if (n != sizeof number) {
				fprintf(stderr, "[ide] truncated overlay sector number\n");
				fclose(f); return false;
			}
			uint32_t sector = uint32_t(number[0]) | (uint32_t(number[1]) << 8) |
			                  (uint32_t(number[2]) << 16) | (uint32_t(number[3]) << 24);
			std::array<uint8_t, 512> data;
			if (sector >= sectors || fread(data.data(), 1, data.size(), f) != data.size() ||
			    !changed.emplace(sector, data).second) {
				fprintf(stderr, "[ide] invalid overlay sector %u\n", sector);
				fclose(f); return false;
			}
		}
		bool read_error = ferror(f);
		if (fclose(f) || read_error) {
			fprintf(stderr, "[ide] overlay read failed\n");
			return false;
		}
		printf("[ide] loaded %zu overlay sectors from %s\n", changed.size(), path);
		return true;
	}
	void write_regs() {
		uio_cmd({0x61, 0xf000, 0, regs[0], regs[1], regs[2], regs[3], regs[4], regs[5]});
	}
	void get_regs() {
		auto v = uio_read({0x62, 0xf000, 0, 0, 0, 0, 0, 0, 0});
		for (int i = 0; i < 6; i++) regs[i] = v[i+3];
	}
	void status(uint8_t value, uint8_t size = 0, uint8_t error = 0) {
		regs[0] = size | (error << 8);
		regs[5] = (regs[5] & 0xff) | ((value | ((value & 0x81) ? 0 : 0x10)) << 8);
		write_regs();
	}
	void data_write(const std::vector<uint16_t> &data) {
		std::vector<uint16_t> w = {0x61, 0xf0ff, 0};
		w.insert(w.end(), data.begin(), data.end());
		uio_cmd(w);
	}
	std::vector<uint16_t> data_read(unsigned words) {
		std::vector<uint16_t> w(words + 3, 0);
		w[0] = 0x62; w[1] = 0xf0ff;
		auto r = uio_read(w);
		return std::vector<uint16_t>(r.begin() + 3, r.end());
	}
	void set_position(uint32_t pos) {
		--pos;
		uint8_t dev = regs[5] & 0xff;
		if (dev & 0x40) {
			regs[1] = (regs[1] & 0xff) | ((pos & 0xff) << 8);
			regs[2] = (pos >> 8) & 0xffff;
			dev = (dev & 0xf0) | ((pos >> 24) & 15);
		} else {
			uint32_t cyl = pos / (heads * spt);
			uint32_t h = (pos / spt) % heads;
			regs[1] = (regs[1] & 0xff) | (((pos % spt) + 1) << 8);
			regs[2] = cyl;
			dev = (dev & 0xf0) | h;
		}
		regs[5] = (regs[5] & 0xff00) | dev;
	}
	bool read_sector(uint32_t n, uint8_t *buf) {
		auto it = changed.find(n);
		if (it != changed.end()) { memcpy(buf, it->second.data(), 512); return true; }
		if (n >= sectors || fseek(disk, uint64_t(n) * 512, SEEK_SET) ||
		    fread(buf, 1, 512, disk) != 512) {
			fprintf(stderr, "[ide] sector read failed at %u\n", n); return false;
		}
		return true;
	}
	void next_block() {
		transfer = std::min(count, multi ? block : 1u);
		if (!transfer || lba + transfer > sectors) {
			fprintf(stderr, "[ide] invalid transfer LBA %u count %u\n", lba, transfer);
			status(0x45, 0, 4); count = 0; return;
		}
		if (writing) {
			status(0x48 | (write_irq ? 4 : 0), transfer);
			write_irq = true;
			return;
		}
		std::vector<uint16_t> data(transfer * 256);
		for (unsigned s = 0; s < transfer; s++) {
			uint8_t b[512];
			if (!read_sector(lba + s, b)) { status(0x45, 0, 4); count = 0; return; }
			for (unsigned i = 0; i < 256; i++) data[s*256+i] = b[2*i] | (b[2*i+1] << 8);
		}
		lba += transfer;
		count -= transfer;
		regs[1] = (regs[1] & 0xff00) | (count & 0xff);
		set_position(lba);
		data_write(data);
		status(0x4c | (count ? 0 : 2), transfer);
	}
	void finish_write() {
		auto data = data_read(transfer * 256);
		for (unsigned s = 0; s < transfer; s++) {
			auto &b = changed[lba+s];
			for (unsigned i = 0; i < 256; i++) {
				b[2*i] = data[s*256+i]; b[2*i+1] = data[s*256+i] >> 8;
			}
		}
		lba += transfer; count -= transfer;
		regs[1] = (regs[1] & 0xff00) | (count & 0xff);
		set_position(lba);
		if (count) next_block(); else status(0x44);
	}
	void identify() {
		std::vector<uint16_t> id(256, 0);
		id[0] = 0x40; id[1] = sectors / (heads*spt); id[3] = heads;
		id[4] = 512*spt; id[5] = 512; id[6] = spt;
		id[47] = 0x8020; id[48] = 1; id[49] = 0x200; id[50] = 0x4001;
		id[53] = 7; id[54] = id[1]; id[55] = heads; id[56] = spt;
		id[57] = id[60] = sectors; id[58] = id[61] = sectors >> 16;
		id[59] = 0x110; id[80] = 0x7e; id[82] = id[85] = 0x4200;
		id[83] = id[86] = 0x7000; id[84] = id[87] = 0x4000;
		for (int i = 27; i <= 46; i++) id[i] = 0x2020;
		data_write(id);
		memset(regs, 0, sizeof regs);
		status(0x4e, 1);
	}
	void poll(unsigned req) {
		if (req == 0) {
			if (reset) { reset = false; status(0x40); }
			return;
		}
		if (req == 6) {
			if (reset) return;
			get_regs();
			regs[1] = 0x0101; regs[2] = (regs[5] & 0x10) ? 0xffff : 0;
			regs[3] = regs[4] = 0;
			regs[5] &= 0xfff0;
			status(0x80);
			reset = true;
			return;
		}
		if (req == 5) { if (writing) finish_write(); else next_block(); return; }
		if (req != 4) { fprintf(stderr, "[ide] unexpected request %u\n", req); return; }
		get_regs();
		uint8_t cmd = regs[5] >> 8, dev = regs[5] & 0xff;
		printf("[ide] %.3f ms command %02x device %02x count %u\n", sim_ms(), cmd, dev, regs[1] & 255);
		fflush(stdout);
		if (dev & 0x10) { status(0x45, 0, 4); return; }
		if (cmd == 0xec) { identify(); return; }
		if (cmd == 0xc6) {
			block = regs[1] & 255;
			if (!block || block > 32) status(0x45, 0, 4); else status(0x44);
			return;
		}
		if (cmd == 0x91) {
			spt = regs[1] & 255; heads = (dev & 15) + 1;
			if (!spt) { status(0x45, 0, 4); return; }
			status(0x44); return;
		}
		if ((cmd >= 0x10 && cmd <= 0x1f) || cmd == 0x40 || cmd == 0x70 || cmd == 0x90 || cmd == 0xe3) {
			if (cmd >= 0x10 && cmd <= 0x1f) regs[2] = 0;
			status(0x44, 0, cmd == 0x90 ? 1 : 0); return;
		}
		if (cmd != 0x20 && cmd != 0x21 && cmd != 0xc4 &&
		    cmd != 0x30 && cmd != 0x31 && cmd != 0xc5) {
			fprintf(stderr, "[ide] unsupported command %02x\n", cmd);
			status(0x45, 0, 4); return;
		}
		lba = (dev & 0x40) ? ((dev & 15) << 24) | (uint32_t(regs[2]) << 8) | (regs[1] >> 8) :
		      (uint32_t(regs[2]) * heads + (dev & 15)) * spt + (regs[1] >> 8) - 1;
		count = regs[1] & 255; if (!count) count = 256;
		multi = cmd == 0xc4 || cmd == 0xc5;
		writing = cmd == 0x30 || cmd == 0x31 || cmd == 0xc5;
		write_irq = false;
		next_block();
	}
};

static void sdram_scope() { svSetScope(svGetScopeFromName("TOP.tb_top.sdram")); }

// an image at a CPU address; the SDRAM holds 8 MB: minimig_sram_bridge (and
// the CPU's fast paths) keep address bits 22-1, so $F80000 is 0x780000 and
// $A80000 0x280000, where Main's uploads land too
static bool load(const char *file, uint32_t cpu_addr, uint32_t max)
{
	uint32_t byte_addr = cpu_addr & 0x7FFFFF;
	FILE *f = fopen(file, "rb");
	if (!f) { perror(file); return false; }
	std::vector<uint8_t> b(max, 0xFF);
	size_t n = fread(b.data(), 1, max, f);
	fclose(f);
	sdram_scope();
	for (size_t i = 0; i < n; i += 2)
		sdram_poke16((byte_addr + i) >> 1, (b[i] << 8) | b[i + 1]);
	printf("[load] %s: %zu bytes at %06X (SDRAM %06X)\n", file, n, cpu_addr, byte_addr);
	return true;
}

static void monitor()
{
	if (disk_boot) {
		static bool old_start = false, old_busy = false, old_vbl = false, old_irq = false;
		static bool old_ide = false, old_gayle = false;
		auto *r = top->rootp;
		bool ide_sel = r->tb_top__DOT__emu__DOT__fastchip__DOT__sel_ide;
		bool gayle_sel = r->tb_top__DOT__emu__DOT__fastchip__DOT__sel_gayle;
		if (ide_sel && !old_ide) {
			ide_accesses++;
			if (ide_accesses <= 30)
				printf("[ide-access] %.3f ms address %08x state %u\n", sim_ms(),
				       r->tb_top__DOT__emu__DOT__cpu_wrapper__DOT__cpu_addr_m, top->dbg_cpu_state);
		}
		if (gayle_sel && !old_gayle) gayle_accesses++;
		old_ide = ide_sel;
		old_gayle = gayle_sel;
		if (top->dbg_blt_start && !old_start) blits++;
		old_start = top->dbg_blt_start;
		if (old_busy && !top->dbg_blt_busy) {
			printf("[blit] %.3f ms completed=%llu error=%u\n", sim_ms(),
			       (unsigned long long)blits, top->dbg_blt_error);
			fflush(stdout);
		}
		old_busy = top->dbg_blt_busy;
		bool vbl = top->rootp->tb_top__DOT__emu__DOT__minimig__DOT__AGNUS1__DOT__bc1__DOT__vbl_int;
		bool irq = top->rootp->tb_top__DOT__emu__DOT__cpu_wrapper__DOT__cpu_ipl != 7;
		if (vbl && !old_vbl) vbls++;
		if (irq && !old_irq) interrupts++;
		old_vbl = vbl;
		old_irq = irq;
		if (top->dbg_fb_en != last_fb) {
			last_fb = top->dbg_fb_en;
			printf("[fb] %.3f ms enabled=%d size=%ux%u blits=%llu\n", sim_ms(),
			       last_fb, top->dbg_fb_width, top->dbg_fb_height, (unsigned long long)blits);
			fflush(stdout);
		}
		if (!disk_mailbox) return;
	}
	if (top->mon_rd && readtrace > 0) {
		readtrace--;
		printf("%10.4f ms  R %06X %04X%s\n", sim_ms(), top->mon_addr << 1, top->mon_rdata,
		       top->mon_long ? (" long, second " + std::to_string(top->mon_rdata2)).c_str() : "");
	}
	if (!top->mon_wr) return;
	uint32_t a = top->mon_addr << 1;
	if (bustrace) printf("%10.4f ms  W %06X %04X %c%c\n", sim_ms(), a, top->mon_data,
	                     (top->mon_ds & 2) ? 'U' : '-', (top->mon_ds & 1) ? 'L' : '-');
	if ((a & 0xFFFFF0) != 0xF00000) return;
	if (!(a & 2)) { mbox.hi = top->mon_data; return; }
	uint32_t v = ((uint32_t)mbox.hi << 16) | top->mon_data;
	switch ((a >> 2) & 3) {
	case 0:
		printf("[mailbox] %.4f ms result %08X\n", sim_ms(), v);
		mbox.result = ((v & 0xFFFF0000) == 0x600D0000) ? 0 : 1;
		break;
	case 1: putchar(v & 0xFF); fflush(stdout); break;
	case 2: printf("%08X\n", v); fflush(stdout); break;
	case 3:
		printf("[mark] %u at %.6f ms\n", v, sim_ms()); fflush(stdout);
		if (v == 4) key_pending = true;
		break;
	}
}

int main(int argc, char **argv)
{
	Verilated::commandArgs(argc, argv);
	// (fx68k's unique case statements see its uninitialised registers before
	// reset; the checks are the simulator's, Quartus ignores them)
	Verilated::assertOn(false);
	top = new Vtb_top;

	const char *rom = nullptr, *ar = nullptr, *hrt = nullptr, *hdf = nullptr, *overlay = nullptr;
	double run_ms = 300;
	double workbench_key_ms = -1;
	unsigned workbench_key_step = 0;
	int cpu = 0, memory = 3;
	bool quiet = false, accelerate_ide_waits = false, waits_accelerated = false;
	for (int i = 1; i < argc; i++) {
		std::string a = argv[i];
		auto next = [&]() { return (i + 1 < argc) ? argv[++i] : (char *)""; };
		if (a == "--rom") rom = next();
		else if (a == "--ar") ar = next();
		else if (a == "--hrt") hrt = next();
		else if (a == "--cpu") cpu = atoi(next());
		else if (a == "--mem") memory = strtol(next(), nullptr, 0);
		else if (a == "--hdf") hdf = next();
		else if (a == "--ide-overlay") overlay = next();
		else if (a == "--disk-mailbox") disk_mailbox = true;
		else if (a == "--accelerate-ide-waits") accelerate_ide_waits = true;
		else if (a == "--trace-start") trace_start = strtoul(next(), nullptr, 0);
		else if (a == "--trace-end") trace_end = strtoul(next(), nullptr, 0);
		else if (a == "--frame") frame_path = next();
		else if (a == "--rtg-frame") rtg_frame_path = next();
		else if (a == "--workbench-key-ms") workbench_key_ms = atof(next());
		else if (a == "--ms") run_ms = atof(next());
		else if (a == "--quiet") quiet = true;
		else if (a == "--bustrace") bustrace = true;
		else if (a == "--readtrace") readtrace = atoi(next());
	}
	if (!rom) { fprintf(stderr, "usage: %s --rom FILE [--ar FILE] [--cpu N] [--ms T] [--quiet]\n", argv[0]); return 2; }
	Ide ide;
	if (hdf && !ide.open(hdf)) return 2;
	if (overlay && (!hdf || !ide.load_overlay(overlay))) {
		fprintf(stderr, "[ide] overlay requires a valid HDF\n");
		return 2;
	}
	disk_boot = hdf != nullptr;

	top->reset = 1;
	top->hps_uio = 0; top->hps_fpga = 0; top->hps_strobe = 0; top->hps_din = 0;
	sys_cycles(64);
	if (!load(rom, 0xF80000, 0x80000)) return 2;
	if (ar && !load(ar, 0xA80000, 0x80000)) return 2;
	if (hrt && !load(hrt, 0xA10000, 0x70000)) return 2;
	top->reset = 0;
	sys_cycles(256);

	// Main's ApplyConfiguration: halt, the configuration, the status (the
	// cartridge's type before its image), reset, run
	uio_cmd({0xF1, 0x04});                                  // halt
	uio_cmd({0xF3, 0x10});                                  // chipset: AGA
	uio_cmd({0xF4, (uint16_t)cpu});                         // CPU
	uio_cmd({0xF5, (uint16_t)(memory | ((ar || hrt) ? 0x40 : 0))});
	uio_cmd({0xF7, 0x00});                                  // floppy
	if (hdf) {
		uio_cmd({0x61, 0xf006, 0, 0x0009});
		uio_cmd({0x61, 0xf006, 0, 0x0080});
		uio_cmd({0x61, 0xf006, 0, 0x0200});
	}
	uio_cmd({0xF8, (uint16_t)(hdf ? 0x03 : 0)});
	uint16_t st[8] = {0};
	if (ar) st[3] |= 1 << (55 - 48);                        // status bit 55: the Action Replay
	uio_cmd({0x1E, st[0], st[1], st[2], st[3], st[4], st[5], st[6], st[7]});
	uio_cmd({0xF1, 0x07});                                  // halt, CPU reset, user reset
	sys_cycles(1000);
	uio_cmd({0xF1, 0x00});                                  // run

	uint64_t end_half = halfstep + (uint64_t)(run_ms / 1000.0 * 2.0 * CLK114_HZ);
	uint64_t next_report = halfstep;
	while (halfstep < end_half && mbox.result < 0) {
		step_half();
		if (accelerate_ide_waits && !waits_accelerated &&
		    halfstep >= (uint64_t)(1.25 * 2.0 * CLK114_HZ)) {
			// Kickstart 47.115: skip only scsi.device's timer delays, after ROM checksums.
			sdram_scope();
			unsigned addr = (0xfb5e2a & 0x7fffff) >> 1;
			if (sdram_peek16(addr) != 0x48e7 || sdram_peek16(addr + 1) != 0x3030) {
				fprintf(stderr, "[sim] unsupported ROM for accelerated IDE waits\n");
				return 2;
			}
			sdram_poke16(addr, 0x7000);
			sdram_poke16(addr + 1, 0x4e75);
			waits_accelerated = true;
			printf("[sim] accelerated scsi.device startup delays at %.3f ms\n", sim_ms());
		}
		if (hdf && (halfstep % 1024 == 0)) ide.poll(top->dbg_ide_req);
		if (key_pending) {
			key_pending = false;
			printf("[key] the freeze key at %.4f ms\n", sim_ms());
			uio_cmd({0x05, 0x5F});                          // Help pressed
			sys_cycles(4000);
			uio_cmd({0x05, 0xDF});                          // released
		}
		if (workbench_key_ms >= 0 && workbench_key_step < 4 &&
		    sim_ms() >= workbench_key_ms + workbench_key_step * 100) {
			static const uint16_t keys[] = {0x67, 0x12, 0x92, 0xe7};
			uio_cmd({0x05, keys[workbench_key_step++]});
		}
		if (!quiet && halfstep >= next_report) {
			printf("[sim] %.1f ms  cpu_rst %d reset_d %d halt %d  AS %d addr %06X state %d  cachecfg %d turbo %d ide %d fb %d blits %llu busy %d error %u\n", sim_ms(),
			       top->dbg_cpu_rst, top->dbg_reset_d, top->dbg_cpuhlt, top->dbg_chip_as, top->dbg_chip_addr << 1, top->dbg_cpu_state,
			       top->dbg_cachecfg, top->dbg_turbo, top->dbg_ide_req, top->dbg_fb_en,
			       (unsigned long long)blits, top->dbg_blt_busy, top->dbg_blt_error);
			if (disk_boot) {
				auto *r = top->rootp;
				printf("[diag] idecfg %02x present %x status %02x dev %02x ide_access %llu gayle_access %llu intena %04x intreq %04x ipl %u vbls %llu irqs %llu\n",
				       r->tb_top__DOT__emu__DOT__minimig__DOT__USERIO1__DOT__ide_config,
				       r->tb_top__DOT__emu__DOT__fastchip__DOT__gayle__DOT__ide0__DOT__present,
				       r->tb_top__DOT__emu__DOT__fastchip__DOT__gayle__DOT__ide0__DOT__status,
				       r->tb_top__DOT__emu__DOT__fastchip__DOT__gayle__DOT__ide0__DOT__drv_addr,
				       (unsigned long long)ide_accesses, (unsigned long long)gayle_accesses,
				       r->tb_top__DOT__emu__DOT__minimig__DOT__PAULA1__DOT__pi1__DOT__intena,
				       r->tb_top__DOT__emu__DOT__minimig__DOT__PAULA1__DOT__pi1__DOT__intreq,
				       r->tb_top__DOT__emu__DOT__cpu_wrapper__DOT__cpu_ipl,
				       (unsigned long long)vbls, (unsigned long long)interrupts);
			}
			fflush(stdout);
			next_report = halfstep + (uint64_t)((disk_boot ? 0.1 : 0.01) * 2.0 * CLK114_HZ);
		}
	}
	printf("[sim] end at %.3f ms\n", sim_ms());
	if (rtg_frame_path && !capture_rtg()) return 2;
	top->final();
	delete top;
	return mbox.result < 0 ? 3 : mbox.result;
}
