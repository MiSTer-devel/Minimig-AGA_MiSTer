module tb_rtg_blit;

localparam [28:0] DDR_BASE = 29'h04e00000;
localparam MEM_SIZE = 262144;

reg clk = 1'b0;
reg reset = 1'b1;
always #5 clk = ~clk;

reg         start = 1'b0;
reg         abort = 1'b0;
reg   [3:0] op;
reg  [15:0] flags, sstride, dstride, width, height;
reg  [31:0] src, dst, arg0, arg1, aux0, aux1;
wire        busy, done;
wire  [3:0] error, active_op;
wire        barrier_req;
reg         barrier_ack = 1'b0;

wire [28:0] mem_address;
wire  [7:0] mem_burstcount;
wire        mem_read;
reg  [63:0] mem_readdata = 64'd0;
reg         mem_readdatavalid = 1'b0;
wire [63:0] mem_writedata;
wire  [7:0] mem_byteenable;
wire        mem_write;
reg         mem_waitrequest = 1'b0;

rtg_blit dut
(
	.clk(clk),
	.reset(reset),
	.start(start),
	.abort(abort),
	.op(op),
	.flags(flags),
	.src(src),
	.dst(dst),
	.sstride(sstride),
	.dstride(dstride),
	.width(width),
	.height(height),
	.arg0(arg0),
	.arg1(arg1),
	.aux0(aux0),
	.aux1(aux1),
	.busy(busy),
	.done(done),
	.error(error),
	.active_op(active_op),
	.barrier_req(barrier_req),
	.barrier_ack(barrier_ack),
	.mem_address(mem_address),
	.mem_burstcount(mem_burstcount),
	.mem_read(mem_read),
	.mem_readdata(mem_readdata),
	.mem_readdatavalid(mem_readdatavalid),
	.mem_writedata(mem_writedata),
	.mem_byteenable(mem_byteenable),
	.mem_write(mem_write),
	.mem_waitrequest(mem_waitrequest)
);

reg [7:0] mem [0:MEM_SIZE-1];
reg [7:0] ref_mem [0:MEM_SIZE-1];
reg [7:0] copy_tmp [0:65535];
integer i, y, x, byte_index;
integer cycle = 0;
integer read_wait = 0;
integer read_left = 0;
integer read_address = 0;
integer barrier_count = 0;
reg barrier_answered = 1'b0;
localparam BARRIER_CLOCKS = 24;
localparam JOB_CLOCKS = 4000000;      // more than any job of this test takes
integer busy_clocks = 0;
integer seed = 32'h19ac35df;

function automatic integer mem_byte_index(input [28:0] word_address);
	begin
		mem_byte_index = (word_address - DDR_BASE) * 8;
	end
endfunction

always @(posedge clk) begin
	cycle <= cycle + 1;
	busy_clocks <= busy ? busy_clocks + 1 : 0;
	if (busy_clocks > JOB_CLOCKS) $fatal(1, "the blitter hangs: op=%0d width=%0d height=%0d", op, width, height);
	barrier_ack <= 1'b0;
	// as the memory controller does it: one answer of one clock to a request, at any time,
	// and no other one before the request was taken back
	if (!barrier_req) begin
		barrier_count <= $urandom % BARRIER_CLOCKS;
		barrier_answered <= 1'b0;
	end else if (!barrier_answered) begin
		if (barrier_count == 0) begin
			barrier_ack <= 1'b1;
			barrier_answered <= 1'b1;
		end else
			barrier_count <= barrier_count - 1;
	end

	mem_readdatavalid <= 1'b0;
	mem_waitrequest <= $urandom % 3 == 0;      // the memory is not always free
	if (read_left) begin
		if (read_wait) begin
			read_wait <= read_wait - 1;
		end else begin
			for (integer b = 0; b < 8; b = b + 1)
				mem_readdata[b*8 +: 8] <= mem[read_address + b];
			mem_readdatavalid <= 1'b1;
			read_address <= read_address + 8;
			read_left <= read_left - 1;
			read_wait <= 1;
		end
	end else if (mem_read && !mem_waitrequest) begin
		read_address <= mem_byte_index(mem_address);
		read_left <= mem_burstcount;
		read_wait <= 2;
	end

	if (mem_write && !mem_waitrequest) begin
		byte_index = mem_byte_index(mem_address);
		for (integer b = 0; b < 8; b = b + 1)
			if (mem_byteenable[b])
				mem[byte_index + b] <= mem_writedata[b*8 +: 8];
	end
end

task check_memory;
	integer n;
	begin
		for (n = 0; n < MEM_SIZE; n = n + 1)
			if (mem[n] !== ref_mem[n])
				$fatal(1, "memory mismatch at %0d: got %02x expected %02x; op=%0d src=%0d dst=%0d width=%0d stride=%0d/%0d",
				       n, mem[n], ref_mem[n], op, src, dst, width, sstride, dstride);
	end
endtask

task start_job;
	input [3:0] job_op;
	input [15:0] job_flags;
	input [31:0] job_src;
	input [31:0] job_dst;
	input [15:0] job_sstride;
	input [15:0] job_dstride;
	input [15:0] job_width;
	input [15:0] job_height;
	input [31:0] job_arg0;
	begin
		while (busy) @(posedge clk);
		op = job_op;
		flags = job_flags;
		src = job_src;
		dst = job_dst;
		sstride = job_sstride;
		dstride = job_dstride;
		width = job_width;
		height = job_height;
		arg0 = job_arg0;
		start = 1'b1;
		@(posedge clk);
		#1 start = 1'b0;
		while (!busy) @(posedge clk);
		while (busy) @(posedge clk);
		#1;
	end
endtask

task run_fill;
	input [31:0] d;
	input [15:0] pitch;
	input [15:0] w;
	input [15:0] h;
	input [31:0] pattern;
	integer yy, xx;
	reg [7:0] pattern_bytes [0:3];
	begin
		pattern_bytes[0] = pattern[31:24];
		pattern_bytes[1] = pattern[23:16];
		pattern_bytes[2] = pattern[15:8];
		pattern_bytes[3] = pattern[7:0];
		for (yy = 0; yy < h; yy = yy + 1)
			for (xx = 0; xx < w; xx = xx + 1)
				ref_mem[d + yy*pitch + xx] = pattern_bytes[xx & 3];
		start_job(4'd1, 16'd0, 32'd0, d, 16'd0, pitch, w, h, pattern);
		if (error != 0 || !done)
			$fatal(1, "fill failed with error %0d", error);
		check_memory();
	end
endtask

task run_copy;
	input [31:0] s;
	input [31:0] d;
	input [15:0] spitch;
	input [15:0] dpitch;
	input [15:0] w;
	input [15:0] h;
	input reverse;
	integer yy, xx, n;
	reg [31:0] start_s, start_d;
	begin
		n = 0;
		for (yy = 0; yy < h; yy = yy + 1)
			for (xx = 0; xx < w; xx = xx + 1) begin
				copy_tmp[n] = ref_mem[s + yy*spitch + xx];
				n = n + 1;
			end
		n = 0;
		for (yy = 0; yy < h; yy = yy + 1)
			for (xx = 0; xx < w; xx = xx + 1) begin
				ref_mem[d + yy*dpitch + xx] = copy_tmp[n];
				n = n + 1;
			end
		start_s = reverse ? s + (h-1)*spitch : s;
		start_d = reverse ? d + (h-1)*dpitch : d;
		start_job(4'd2, reverse ? 16'd4 : 16'd0,
		          start_s, start_d, spitch, dpitch, w, h, 32'd0);
		if (error != 0 || !done)
			$fatal(1, "copy failed with error %0d", error);
		check_memory();
	end
endtask

task run_line;
	input [31:0] d;
	input [15:0] pitch;
	input [2:0] bytes_per_pixel;
	input signed [15:0] dx;
	input signed [15:0] dy;
	input [31:0] colour;
	integer x, yy, ax, ay, long_axis, short_axis, err, step;
	integer address, k, xmove, ymove, sx, sy;
	begin
		x = 0;
		yy = 0;
		ax = dx < 0 ? -dx : dx;
		ay = dy < 0 ? -dy : dy;
		long_axis = ax >= ay ? ax : ay;
		short_axis = ax >= ay ? ay : ax;
		sx = dx < 0 ? -1 : 1;
		sy = dy < 0 ? -1 : 1;
		err = long_axis >> 1;

		for (step = 0; step <= long_axis; step = step + 1) begin
			address = d + yy*pitch + x*bytes_per_pixel;
			for (k = 0; k < bytes_per_pixel; k = k + 1)
				ref_mem[address + k] =
					colour[(bytes_per_pixel - k - 1)*8 +: 8];

			err = err + short_axis;
			xmove = 0;
			ymove = 0;
			if (ax >= ay) xmove = sx;
			else ymove = sy;
			if (err >= long_axis) begin
				err = err - long_axis;
				if (ax >= ay) ymove = sy;
				else xmove = sx;
			end
			x = x + xmove;
			yy = yy + ymove;
		end

		while (busy) @(posedge clk);
		op = 4'd3;
		flags = bytes_per_pixel - 1'b1;
		src = 32'd0;
		dst = d;
		sstride = 16'd0;
		dstride = pitch;
		width = 16'd0;
		height = 16'd0;
		arg0 = colour;
		arg1 = 32'd0;
		aux0 = $signed(dx);
		aux1 = $signed(dy);
		start = 1'b1;
		@(posedge clk);
		#1 start = 1'b0;
		while (!busy) @(posedge clk);
		while (busy) @(posedge clk);
		#1;
		if (error != 0 || !done)
			$fatal(1, "line failed with error %0d", error);
		check_memory();
	end
endtask

task run_template;
	input [31:0] s;
	input [31:0] d;
	input [15:0] spitch;
	input [15:0] dpitch;
	input [2:0] bytes_per_pixel;
	input [15:0] w;
	input [15:0] h;
	input [31:0] fg;
	input [31:0] bg;
	input transparent;
	integer yy, xx, k, source_byte, bit_value, address;
	reg [7:0] mask_byte;
	reg [31:0] colour;
	begin
		for (yy = 0; yy < h; yy = yy + 1)
			for (source_byte = 0; source_byte < (w + 7) / 8; source_byte = source_byte + 1) begin
				mask_byte = $urandom;
				mem[s + yy*spitch + source_byte] = mask_byte;
				ref_mem[s + yy*spitch + source_byte] = mask_byte;
			end

		for (yy = 0; yy < h; yy = yy + 1)
			for (xx = 0; xx < w; xx = xx + 1) begin
				bit_value = ref_mem[s + yy*spitch + (xx >> 3)] &
				            (8'h80 >> (xx & 7));
				if (bit_value || !transparent) begin
					colour = bit_value ? fg : bg;
					address = d + yy*dpitch + xx*bytes_per_pixel;
					for (k = 0; k < bytes_per_pixel; k = k + 1)
						ref_mem[address + k] =
							colour[(bytes_per_pixel - k - 1)*8 +: 8];
				end
			end

		arg1 = bg;
		start_job(4'd4, (bytes_per_pixel - 1'b1) | (transparent ? 16'd8 : 16'd0),
		          s, d, spitch, dpitch, w, h, fg);
		if (error != 0 || !done)
			$fatal(1, "template failed with error %0d", error);
		if (error != 0)
			$fatal(1, "template status failure");
		check_memory();
	end
endtask

task run_planar;
	input [31:0] s;
	input [31:0] palette;
	input [31:0] d;
	input [15:0] spitch;
	input [15:0] dpitch;
	input [2:0] bytes_per_pixel;
	input [15:0] w;
	input [15:0] h;
	input [3:0] depth;
	integer p, yy, xx, b, pen, address, index;
	reg [31:0] colour;
	reg [7:0] mask_byte;
	begin
		for (index = 0; index < 256; index = index + 1) begin
			colour = 32'h12345678 + index * 32'h01030507;
			for (b = 0; b < 4; b = b + 1) begin
				mem[palette + index*4 + b] = colour[(3-b)*8 +: 8];
				ref_mem[palette + index*4 + b] = colour[(3-b)*8 +: 8];
			end
		end

		for (p = 0; p < depth; p = p + 1)
			for (yy = 0; yy < h; yy = yy + 1)
				for (b = 0; b < (w + 7) / 8; b = b + 1) begin
					mask_byte = $urandom;
					address = s + p*spitch*h + yy*spitch + b;
					mem[address] = mask_byte;
					ref_mem[address] = mask_byte;
				end

		for (yy = 0; yy < h; yy = yy + 1)
			for (xx = 0; xx < w; xx = xx + 1) begin
				pen = 0;
				for (p = 0; p < depth; p = p + 1)
					if (ref_mem[s + p*spitch*h + yy*spitch + (xx >> 3)] &
					    (8'h80 >> (xx & 7)))
						pen = pen | (1 << p);
				address = d + yy*dpitch + xx*bytes_per_pixel;
				colour = bytes_per_pixel == 1 ? pen : 32'h12345678 + pen * 32'h01030507;
				for (b = 0; b < bytes_per_pixel; b = b + 1)
					ref_mem[address + b] =
						colour[(bytes_per_pixel - b - 1)*8 +: 8];
			end

		aux0 = palette;
		aux1 = (depth << 8) | ((1 << depth) - 1);
		start_job(4'd5, bytes_per_pixel - 1'b1,
		          s, d, spitch, dpitch, w, h, 32'd0);
		if (error != 0 || !done)
			$fatal(1, "planar failed bpp=%0d depth=%0d error=%0d",
			       bytes_per_pixel, depth, error);
		check_memory();
	end
endtask

initial begin
	integer k, w, h, pitch;
	integer source_address, destination_address;

	flags = 0;
	sstride = 0;
	dstride = 0;
	width = 0;
	height = 0;
	src = 0;
	dst = 0;
	arg0 = 0;
	arg1 = 0;
	aux0 = 0;
	aux1 = 0;
	op = 0;

	for (k = 0; k < MEM_SIZE; k = k + 1) begin
		seed = seed * 32'd1103515245 + 32'd12345;
		mem[k] = seed[31:24];
		ref_mem[k] = mem[k];
	end

	repeat (4) @(posedge clk);
	reset = 1'b0;
	repeat (4) @(posedge clk);

	run_fill(32'd3, 16'd47, 16'd19, 16'd7, 32'h01234567);
	run_copy(32'd1000, 32'd1004, 16'd73, 16'd73, 16'd61, 16'd5, 1'b0);
	run_copy(32'd1000, 32'd1010, 16'd73, 16'd73, 16'd43, 16'd5, 1'b1);
	run_copy(32'd2000, 32'd6000, 16'd97, 16'd111, 16'd71, 16'd8, 1'b0);
	// The widest rows, from and to every alignment: they reach the last word of the row buffer.
	for (k = 0; k < 64; k = k + 1)
		run_copy(32'd1024 + k[2:0], 32'd66048 + k[5:3], 16'd16400, 16'd16400, 16'd16376, 16'd2, 1'b0);
	run_line(32'd12000, 16'd128, 3'd1, 16'sd17, 16'sd0, 32'h0000005a);
	run_line(32'd12008, 16'd128, 3'd2, -16'sd9, 16'sd13, 32'h0000a1b2);
	run_line(32'd18000, 16'd128, 3'd3, 16'sd11, -16'sd7, 32'h00c1d2e3);
	run_line(32'd24000, 16'd128, 3'd4, -16'sd8, -16'sd15, 32'h91a2b3c4);
	run_line(32'd30000, 16'd128, 3'd4, 16'sd0, 16'sd0, 32'h11223344);
	run_template(32'd10000, 32'd45000, 16'd24, 16'd160,
	             3'd1, 16'd17, 16'd4, 32'h0000003c, 32'h00000000, 1'b0);
	run_template(32'd11000, 32'd46000, 16'd24, 16'd160,
	             3'd2, 16'd31, 16'd7, 32'h0000a1b2, 32'h00000f1e, 1'b1);
	run_template(32'd12000, 32'd47000, 16'd32, 16'd192,
	             3'd3, 16'd47, 16'd8, 32'h00c1d2e3, 32'h00112233, 1'b0);
	run_template(32'd13000, 32'd50000, 16'd32, 16'd192,
	             3'd4, 16'd29, 16'd6, 32'h91a2b3c4, 32'h10203040, 1'b1);
	run_planar(32'd3003, 32'd58000, 32'd52000, 16'd16, 16'd192,
	           3'd1, 16'd31, 16'd6, 4'd4);
	run_planar(32'd4003, 32'd59000, 32'd54000, 16'd16, 16'd192,
	           3'd2, 16'd37, 16'd5, 4'd5);
	run_planar(32'd8003, 32'd60000, 32'd57000, 16'd16, 16'd192,
	           3'd3, 16'd29, 16'd4, 4'd6);
	run_planar(32'd12003, 32'd61000, 32'd59000, 16'd16, 16'd160,
	           3'd4, 16'd23, 16'd3, 4'd8);
	run_planar(32'd70000, 32'd180000, 32'd210000, 16'd1024, 16'd32768,
	           3'd4, 16'd8192, 16'd1, 4'd8);

	start_job(4'd1, 16'd0, 32'd0, 32'h007fffff, 16'd0, 16'd2,
	          16'd2, 16'd1, 32'd0);
	if (error != 4'd1)
		$fatal(1, "fill crossing VRAM boundary accepted");
	start_job(4'd2, 16'd0, 32'h007fffff, 32'd0, 16'd2, 16'd2,
	          16'd2, 16'd1, 32'd0);
	if (error != 4'd1)
		$fatal(1, "copy crossing source VRAM boundary accepted");
	start_job(4'd2, 16'd4, 32'd1, 32'd100, 16'd2, 16'd2,
	          16'd1, 16'd2, 32'd0);
	if (error != 4'd1)
		$fatal(1, "reverse copy with source underflow accepted");
	aux0 = 0;
	aux1 = 32'h101;
	start_job(4'd5, 16'd0, 32'h007fffff, 32'd100, 16'd2, 16'd16,
	          16'd16, 16'd1, 32'd0);
	if (error != 4'd1)
		$fatal(1, "planar source crossing VRAM boundary accepted");

	for (k = 0; k < 40; k = k + 1) begin
		w = 1 + (($urandom % 180) & 16'hffff);
		h = 1 + (($urandom % 10) & 16'hffff);
		pitch = 256 + (($urandom % 32) & 16'hffff);
		if (($urandom & 1)) begin
			run_fill($urandom % 16000, pitch, w, h, $urandom);
		end else begin
			source_address = $urandom % 16000;
			destination_address = 24000 + ($urandom % 16000);
			run_copy(source_address, destination_address, pitch, pitch + 8, w, h, 1'b0);
		end
	end

	for (k = 0; k < 24; k = k + 1) begin
		w = 1 + ($urandom % 64);
		h = 1 + ($urandom % 48);
		run_line(32'd30000 + ($urandom % 8000), 16'd192,
		         1 + ($urandom % 4),
		         ($urandom & 1) ? w : -w,
		         ($urandom & 1) ? h : -h, $urandom);
	end

	// A long job must stop at a command boundary and report an abort.
	op = 4'd1;
	flags = 16'd0;
	src = 32'd0;
	dst = 32'd0;
	sstride = 16'd0;
	dstride = 16'd16376;
	width = 16'd16376;
	height = 16'd512;
	arg0 = 32'h89abcdef;
	start = 1'b1;
	@(posedge clk);
	#1 start = 1'b0;
	while (!busy) @(posedge clk);
	repeat (20) @(posedge clk);
	abort = 1'b1;
	@(posedge clk);
	#1 abort = 1'b0;
	while (busy) @(posedge clk);
	#1;
	if (error != 4'd4)
		$fatal(1, "expected abort error 4, got %0d", error);
	$display("RTG blitter extended tests passed after %0d cycles", cycle);
	$finish;
end

initial begin
	#100000000;
	$fatal(1, "timeout");
end

endmodule
