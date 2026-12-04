module tb_rtg_regs;

reg clk = 0;
always #5 clk = ~clk;

reg reset = 1;
reg aen = 0, rd = 0, wr = 0;
reg [11:1] rs = 0;
reg [15:0] din = 0;
wire ready;
wire [15:0] dout;

wire [15:0] blt_flags, blt_sstride, blt_dstride;
wire [15:0] blt_width, blt_height;
wire [31:0] blt_src, blt_dst, blt_arg0, blt_arg1, blt_aux0, blt_aux1;
wire [3:0] blt_op;
wire blt_start, blt_abort;

rtg dut
(
	.clk(clk),
	.aen(aen),
	.rd(rd),
	.wr(wr),
	.reset(reset),
	.rs(rs),
	.ready(ready),
	.data_in(din),
	.data_out(dout),
	.pal_dr(24'd0),
	.blt_busy(1'b0),
	.blt_done(1'b0),
	.blt_error(4'd0),
	.blt_active_op(4'd0),
	.blt_flags(blt_flags),
	.blt_src(blt_src),
	.blt_dst(blt_dst),
	.blt_sstride(blt_sstride),
	.blt_dstride(blt_dstride),
	.blt_width(blt_width),
	.blt_height(blt_height),
	.blt_arg0(blt_arg0),
	.blt_arg1(blt_arg1),
	.blt_aux0(blt_aux0),
	.blt_aux1(blt_aux1),
	.blt_op(blt_op),
	.blt_start(blt_start),
	.blt_abort(blt_abort)
);

task write_word;
	input [11:1] address;
	input [15:0] value;
	begin
		@(negedge clk);
		rs = address;
		din = value;
		aen = 1;
		wr = 1;
		@(negedge clk);
		wr = 0;
		aen = 0;
	end
endtask

task read_word;
	input [11:1] address;
	output [15:0] value;
	begin
		@(negedge clk);
		rs = address;
		aen = 1;
		rd = 1;
		@(negedge clk);
		while (!ready) @(negedge clk);
		value = dout;
		rd = 0;
		aen = 0;
	end
endtask

reg [15:0] value;

initial begin
	repeat (3) @(negedge clk);
	reset = 0;

	// B80110 and B80112: capability and ABI version.
	read_word(11'h088, value);
	if (value != 16'h00ff) $fatal(1, "bad BLT_CAPS %04x", value);
	read_word(11'h089, value);
	if (value != 16'h0100) $fatal(1, "bad BLT_VERSION %04x", value);

	// B8011C onwards is the descriptor window.
	write_word(11'h08e, 16'h0003);
	write_word(11'h090, 16'h1234);
	write_word(11'h091, 16'h5678);
	write_word(11'h08d, 16'h0002);
	@(negedge clk);
	if (blt_flags != 16'h0003 || blt_src != 32'h12345678 ||
	    blt_op != 4'd2)
		$fatal(1, "B8011C descriptor/command decode failed");

	// B800xx and B802xx must not decode as the blitter.
	write_word(11'h008, 16'hffff);
	@(negedge clk);
	if (blt_start) $fatal(1, "B800xx incorrectly started blitter");
	write_word(11'h108, 16'hffff);
	@(negedge clk);
	if (blt_start) $fatal(1, "B802xx incorrectly started blitter");

	$display("RTG register window test passed");
	$finish;
end

endmodule
