// Copyright 2020
//
// This file is part of Minimig
//
// Minimig is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 3 of the License, or
// (at your option) any later version.
//
// Minimig is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <http:// www.gnu.org/licenses/>.
//
//
//----------------------------------------------------------------------------------
//----------------------------------------------------------------------------------  
// REGISTER MAP
// B80100:B80101 :  8:0 : ADDR[24:16]
// B80102:B80103 : 15:0 : ADDR[15:0]
// B80104:B80105 : 5:0  : FORMAT[5:0]
// B80106:B80107 :    0 : ENABLE
// B80108:B80109 : 11:0 : HSIZE
// B8010A:B8010B : 11:0 : VSIZE
// B8010C:B8010D : 13:0 : STRIDE
// B8010E:B8010F :  7:0 : ID = 50 / VERSION = 01

// B80400..B807FF CLUT : 256 * 32bits 00 / RR / GG / BB
//
// B80110..B8013F RTG blitter, versioned ABI documented in
// docs/rtg_blitter.md.  The engine owns command progress; this module
// snapshots the descriptor and presents capability/status registers.

// The base address is committed as a whole when its low word is written:
// a write to B80100 goes to a holding register, a write to B80102 loads
// base = {held high word, low word} in one clock.  A longword write from the
// CPU (high word first) therefore never shows the scaler a half-updated base.

module rtg
(
	input             clk,           // clock
	input             aen,           // adress enable
	input             rd,            // read enable
	input             wr,            // write enable
	input             reset,         // reset
	input      [11:1] rs,            // register select (address)
	output            ready,

	input      [15:0] data_in,       // bus data in
	output     [15:0] data_out,      // bus data out

	output reg        ena,
	output reg [11:0] hsize,
	output reg [11:0] vsize,
	output reg [4:0]  format,
	output reg [31:0] base,
	output reg [13:0] stride,
	output            pal_clk,
	output     [23:0] pal_dw,
	input      [23:0] pal_dr,
	output     [7:0]  pal_a,
	output            pal_wr,

	output reg        blt_start,
	output reg        blt_abort,
	input             blt_busy,
	input             blt_done,
	input       [3:0] blt_error,
	input       [3:0] blt_active_op,
	output reg [15:0] blt_flags,
	output reg [31:0] blt_src,
	output reg [31:0] blt_dst,
	output reg [15:0] blt_sstride,
	output reg [15:0] blt_dstride,
	output reg [15:0] blt_width,
	output reg [15:0] blt_height,
	output reg [31:0] blt_arg0,
	output reg [31:0] blt_arg1,
	output reg [31:0] blt_aux0,
	output reg [31:0] blt_aux1,
	output reg  [3:0] blt_op
);

reg [23:0] rpal;
reg [15:0] base_hi;

wire r_en  = aen && (rs[11:4]  == 'h10);
wire r_pal = aen && (rs[11:10] == 1);
wire r_blt = aen && (rs >= 11'h088) && (rs <= 11'h09f);
wire [10:0] blt_delta = rs - 11'h080;
wire [4:0] blt_reg = blt_delta[4:0];

// writing of output port
always @(posedge clk) begin
	blt_start <= 1'b0;
	blt_abort <= 1'b0;
	if (reset) ena<=0;
	else if(wr) begin
		if(r_en) begin
			case(rs[3:1])
				0: base_hi     <= data_in;
				1: base        <= {base_hi, data_in};
				2: format      <= data_in[4:0];
				3: ena         <= data_in[0];
				4: hsize       <= data_in[11:0];
				5: vsize       <= data_in[11:0];
				6: stride      <= data_in[13:0];
			endcase
		end
		else if(r_blt) begin
			case(blt_reg)
				5'h0d: begin
					if (~|data_in[3:0]) blt_abort <= 1'b1;
					else if (!blt_busy) begin
						blt_op    <= data_in[3:0];
						blt_start <= 1'b1;
					end
				end
				5'h0e: blt_flags       <= data_in;
				5'h10: blt_src[31:16]   <= data_in;
				5'h11: blt_src[15:0]    <= data_in;
				5'h12: blt_dst[31:16]   <= data_in;
				5'h13: blt_dst[15:0]    <= data_in;
				5'h14: blt_sstride      <= data_in;
				5'h15: blt_dstride      <= data_in;
				5'h16: blt_width        <= data_in;
				5'h17: blt_height       <= data_in;
				5'h18: blt_arg0[31:16]  <= data_in;
				5'h19: blt_arg0[15:0]   <= data_in;
				5'h1a: blt_arg1[31:16]  <= data_in;
				5'h1b: blt_arg1[15:0]   <= data_in;
				5'h1c: blt_aux0[31:16]  <= data_in;
				5'h1d: blt_aux0[15:0]   <= data_in;
				5'h1e: blt_aux1[31:16]  <= data_in;
				5'h1f: blt_aux1[15:0]   <= data_in;
				default:;
			endcase
		end
		else if(r_pal) begin
			if (!rs[1]) rpal[23:16] <= data_in[7:0];
			       else rpal[15:0]  <= data_in;
		end
	end
end

reg [15:0] dout;
always @(posedge clk) begin
	dout <= 16'h0000;
	if(r_en) begin
		case(rs[3:1])
			0: dout <= base_hi;
			1: dout <= base[15:0];
			2: dout <= {11'd0,format};
			3: dout <= {15'd0,ena};
			4: dout <= {4'd0,hsize};
			5: dout <= {4'd0,vsize};
			6: dout <= {2'd0,stride};
			7: dout <= 16'h5001;
		endcase
	end
	if(r_blt) begin
		case(blt_reg)
			5'h08: dout <= 16'h00ff;
			5'h09: dout <= 16'h0100;
			5'h0a: dout <= {4'd0, blt_active_op, blt_error, 2'b00, blt_done, blt_busy};
			5'h0b: dout <= 16'd16376;
			5'h0c: dout <= 16'd4095;
			5'h0e: dout <= blt_flags;
			5'h10: dout <= blt_src[31:16];
			5'h11: dout <= blt_src[15:0];
			5'h12: dout <= blt_dst[31:16];
			5'h13: dout <= blt_dst[15:0];
			5'h14: dout <= blt_sstride;
			5'h15: dout <= blt_dstride;
			5'h16: dout <= blt_width;
			5'h17: dout <= blt_height;
			5'h18: dout <= blt_arg0[31:16];
			5'h19: dout <= blt_arg0[15:0];
			5'h1a: dout <= blt_arg1[31:16];
			5'h1b: dout <= blt_arg1[15:0];
			5'h1c: dout <= blt_aux0[31:16];
			5'h1d: dout <= blt_aux0[15:0];
			5'h1e: dout <= blt_aux1[31:16];
			5'h1f: dout <= blt_aux1[15:0];
			default:;
		endcase
	end
	if (r_pal) dout <= rs[1] ? pal_dr[15:0] : {8'd0,pal_dr[23:16]};
end

reg [2:0] rd_r;
always @(posedge clk) rd_r <= rd_ready ? 3'd0 : {rd_r[1:0],aen & rd};
wire rd_ready = r_pal ? rd_r[2] : rd_r[0];

assign pal_clk  = clk;
assign pal_a    = rs[9:2];
assign pal_wr   = wr & r_pal;
assign pal_dw   = rs[1] ? {rpal[23:16],data_in} : {data_in[7:0],rpal[15:0]};

assign data_out = aen ? dout : 16'h0000;
assign ready    = aen & (wr | rd_ready);

endmodule
