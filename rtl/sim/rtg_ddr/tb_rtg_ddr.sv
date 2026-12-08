module tb_rtg_ddr;

reg clk = 1'b0;
always #5 clk = ~clk;

reg reset_n = 1'b0;
reg cache_rst = 1'b0;
reg [3:0] cpu_cache_ctrl = 4'b0001;
reg barrier_req = 1'b0;
wire barrier_ack;

wire ddram_clk, ddram_busy, ddram_dout_ready;
wire [7:0] ddram_burstcount, ddram_be;
wire [28:0] ddram_addr;
wire [63:0] ddram_dout, ddram_din;
wire ddram_rd, ddram_we;

reg [28:1] cpu_addr = 0;
reg cpu_cs = 1'b0, cpu_u = 1'b0, cpu_l = 1'b0;
reg [1:0] cpu_state = 2'd0;
reg [15:0] cpu_wr = 16'd0;
wire [15:0] cpu_rd, cpu_rd_hi;
wire ramready, ramready_l;

reg [28:0] mem_address = 0;
reg [7:0] mem_burstcount = 1, mem_byteenable = 8'hff;
reg mem_read = 0, mem_write = 0;
reg [63:0] mem_writedata = 0;
wire [63:0] mem_readdata;
wire mem_readdatavalid, mem_waitrequest;

wire [15:0] dma_rd;
wire dma_ack;

ddr3_model #(.LAT(4)) ddr
(
	.clk(ddram_clk),
	.busy(ddram_busy),
	.burstcnt(ddram_burstcount),
	.addr(ddram_addr),
	.dout(ddram_dout),
	.dout_ready(ddram_dout_ready),
	.rd(ddram_rd),
	.din(ddram_din),
	.be(ddram_be),
	.we(ddram_we)
);

ddram_ctrl dut
(
	.sysclk(clk),
	.reset_n(reset_n),
	.cache_rst(cache_rst),
	.cache_inhibit(1'b0),
	.cpu_cache_ctrl(cpu_cache_ctrl),
	.dcache_sw_en(1'b1),
	.DDRAM_CLK(ddram_clk),
	.DDRAM_BUSY(ddram_busy),
	.DDRAM_BURSTCNT(ddram_burstcount),
	.DDRAM_ADDR(ddram_addr),
	.DDRAM_DOUT(ddram_dout),
	.DDRAM_DOUT_READY(ddram_dout_ready),
	.DDRAM_RD(ddram_rd),
	.DDRAM_DIN(ddram_din),
	.DDRAM_BE(ddram_be),
	.DDRAM_WE(ddram_we),
	.mem2_address(mem_address),
	.mem2_burstcount(mem_burstcount),
	.mem2_read(mem_read),
	.mem2_readdata(mem_readdata),
	.mem2_readdatavalid(mem_readdatavalid),
	.mem2_writedata(mem_writedata),
	.mem2_byteenable(mem_byteenable),
	.mem2_write(mem_write),
	.mem2_waitrequest(mem_waitrequest),
	.blt_barrier_req(barrier_req),
	.blt_barrier_ack(barrier_ack),
	.cpuAddr(cpu_addr),
	.cpuCS(cpu_cs),
	.cpustate(cpu_state),
	.cpuL(cpu_l),
	.cpuU(cpu_u),
	.cpuWR(cpu_wr),
	.cpuRD(cpu_rd),
	.ramshared(1'b0),
	.cpuLong(1'b0),
	.ramready(ramready),
	.cpuLong1(1'b0),
	.cpuWR_lo(16'd0),
	.cpuRD_hi(cpu_rd_hi),
	.ramready_l(ramready_l),
	.dmaAddr(28'd0),
	.dmaCS(1'b0),
	.dmaWE(1'b0),
	.dmaL(1'b0),
	.dmaU(1'b0),
	.dmaWR(16'd0),
	.dmaRD(dma_rd),
	.dmaACK(dma_ack)
);

task cpu_write;
	input [28:1] address;
	input [15:0] value;
	begin
		@(negedge clk);
		cpu_addr = address;
		cpu_wr = value;
		cpu_cs = 1'b1;
		cpu_state = 2'd3;
		while (!ramready) @(negedge clk);
		@(negedge clk);
		cpu_cs = 1'b0;
		cpu_state = 2'd0;
	end
endtask

task cpu_read;
	input [28:1] address;
	output [15:0] value;
	begin
		@(negedge clk);
		cpu_addr = address;
		cpu_cs = 1'b1;
		cpu_state = 2'd2;
		while (!ramready) @(negedge clk);
		value = cpu_rd;
		@(negedge clk);
		cpu_cs = 1'b0;
		cpu_state = 2'd0;
	end
endtask

task secondary_write;
	input [28:0] address;
	input [63:0] value;
	begin
		@(negedge clk);
		mem_address = address;
		mem_burstcount = 1;
		mem_writedata = value;
		mem_byteenable = 8'hff;
		mem_write = 1'b1;
		while (mem_waitrequest) @(negedge clk);
		@(negedge clk);
		mem_write = 1'b0;
		repeat (4) @(negedge clk);
	end
endtask

task secondary_read;
	input [28:0] address;
	output [63:0] value;
	begin
		@(negedge clk);
		mem_address = address;
		mem_burstcount = 1;
		mem_read = 1'b1;
		while (mem_waitrequest) @(negedge clk);
		@(negedge clk);
		mem_read = 1'b0;
		while (!mem_readdatavalid) @(negedge clk);
		value = mem_readdata;
	end
endtask

task barrier;
	begin
		@(negedge clk);
		barrier_req = 1'b1;
		while (!barrier_ack) @(negedge clk);
		@(negedge clk);
		barrier_req = 1'b0;
	end
endtask

reg [15:0] got;
reg [63:0] got64;
integer ack_count;
localparam [28:1] CPU_WORD = 28'h03800000;
localparam [28:0] DDR_WORD = 29'h04e00000;

initial begin
	repeat (8) @(negedge clk);
	reset_n = 1'b1;
	cache_rst = 1'b1;
	repeat (600) @(negedge clk);

	cpu_write(CPU_WORD, 16'h1234);
	barrier();
	secondary_read(DDR_WORD, got64);
	if (got64[15:0] != 16'h1234)
		$fatal(1, "queued CPU write missing after start barrier: %016h", got64);

	cpu_read(CPU_WORD, got);
	if (got != 16'h1234)
		$fatal(1, "CPU read after queued write got %04x", got);

	secondary_write(DDR_WORD, 64'h000000000000a55a);
	barrier();
	cpu_read(CPU_WORD, got);
	if (got != 16'ha55a)
		$fatal(1, "stale CPU cache after end barrier: got %04x", got);

	// TG68K can leave CACR's clear bit set after the CPU-requested clear.
	@(negedge clk);
	cpu_cache_ctrl = 4'b1001;
	repeat (600) @(negedge clk);
	secondary_write(DDR_WORD, 64'h000000000000c33c);
	barrier();
	cpu_read(CPU_WORD, got);
	if (got != 16'hc33c)
		$fatal(1, "stale CPU cache with CACR clear bit held high: got %04x", got);

	secondary_write(DDR_WORD, 64'h0000000000005678);
	@(negedge clk);
	cpu_cache_ctrl = 4'b0001;
	repeat (5) @(negedge clk);
	cpu_cache_ctrl = 4'b1001;
	while (dut.cache_init_done) @(negedge clk);
	barrier();
	if (!dut.cache_init_done || dut.cache_clear_pending)
		$fatal(1, "barrier acknowledged before overlapping cache clears completed");
	cpu_read(CPU_WORD, got);
	if (got != 16'h5678)
		$fatal(1, "stale CPU cache after overlapping clears: got %04x", got);

	@(negedge clk);
	barrier_req = 1'b1;
	ack_count = 0;
	repeat (1200) begin
		@(negedge clk);
		if (barrier_ack) ack_count = ack_count + 1;
	end
	barrier_req = 1'b0;
	if (ack_count != 1)
		$fatal(1, "held barrier request acknowledged %0d times", ack_count);

	$display("RTG DDR coherence/barrier test passed");
	$finish;
end

initial begin
	#5000000;
	$fatal(1, "RTG DDR test timeout");
end

endmodule
