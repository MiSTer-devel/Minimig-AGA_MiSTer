// RTG byte blitter for the MiSTer Minimig frame buffer.
//
// The descriptor is captured at start.  Memory traffic is a 64-bit
// Avalon master; every start/end passes through the DDR controller's
// cache/write-queue barrier.

module rtg_blit
(
	input             clk,
	input             reset,

	input             start,
	input             abort,
	input       [3:0] op,
	input      [15:0] flags,
	input      [31:0] src,
	input      [31:0] dst,
	input      [15:0] sstride,
	input      [15:0] dstride,
	input      [15:0] width,
	input      [15:0] height,
	input      [31:0] arg0,
	input      [31:0] arg1,
	input      [31:0] aux0,
	input      [31:0] aux1,

	output reg        busy,
	output reg        done,
	output reg  [3:0] error,
	output reg  [3:0] active_op,

	output reg        barrier_req,
	input             barrier_ack,

	output reg [28:0] mem_address,
	output reg  [7:0] mem_burstcount,
	output reg        mem_read,
	input      [63:0] mem_readdata,
	input             mem_readdatavalid,
	output reg [63:0] mem_writedata,
	output reg  [7:0] mem_byteenable,
	output reg        mem_write,
	input             mem_waitrequest
);

localparam [3:0]
	OP_ABORT    = 4'd0,
	OP_FILL     = 4'd1,
	OP_COPY     = 4'd2,
	OP_LINE     = 4'd3,
	OP_TEMPLATE = 4'd4,
	OP_PLANAR   = 4'd5;

localparam [5:0]
	ST_IDLE        = 6'd0,
	ST_START_BARRIER = 6'd1,
	ST_FILL_PREP   = 6'd2,
	ST_FILL_SEND   = 6'd3,
	ST_COPY_READ_CMD = 6'd4,
	ST_COPY_READ_DATA = 6'd5,
	ST_COPY_PREP   = 6'd6,
	ST_COPY_LOAD0  = 6'd7,
	ST_COPY_LOAD1  = 6'd8,
	ST_COPY_LOAD2  = 6'd9,
	ST_COPY_PACK   = 6'd10,
	ST_COPY_SEND   = 6'd11,
	ST_END_BARRIER = 6'd12,
	ST_FINISH      = 6'd13,
	ST_ERROR       = 6'd14,
	ST_LINE_INIT   = 6'd15,
	ST_LINE_READ_CMD = 6'd16,
	ST_LINE_READ_DATA = 6'd17,
	ST_LINE_WRITE_PREP = 6'd18,
	ST_LINE_WRITE_SEND = 6'd19,
	ST_LINE_NEXT_PIXEL = 6'd20,
	ST_TEMPLATE_ROW_INIT = 6'd21,
	ST_TEMPLATE_READ_CMD = 6'd22,
	ST_TEMPLATE_READ_DATA = 6'd23,
	ST_TEMPLATE_PIXEL = 6'd24,
	ST_TEMPLATE_LOAD0 = 6'd25,
	ST_TEMPLATE_LOAD1 = 6'd26,
	ST_TEMPLATE_DECIDE = 6'd27,
	ST_TEMPLATE_NEXT = 6'd28,
	ST_PLANAR_PALETTE_CMD = 6'd29,
	ST_PLANAR_PALETTE_DATA = 6'd30,
	ST_PLANAR_ROW_INIT = 6'd31,
	ST_PLANAR_PLANE_CMD = 6'd32,
	ST_PLANAR_PLANE_DATA = 6'd33,
	ST_PLANAR_PIXEL = 6'd34,
	ST_PLANAR_BIT = 6'd35,
	ST_PLANAR_BIT_LOAD = 6'd36,
	ST_PLANAR_BIT_DECIDE = 6'd37,
	ST_PLANAR_PALETTE_READ = 6'd38,
	ST_PLANAR_PALETTE_WAIT = 6'd39,
	ST_PLANAR_NEXT = 6'd40,
	ST_PLANAR_BIT_WAIT = 6'd41,
	ST_VALIDATE = 6'd42,
	ST_EXECUTE = 6'd43,
	ST_VALIDATE_RANGE = 6'd44,
	ST_VALIDATE_RESULT = 6'd45;

localparam [28:0] RTG_DDR_WORD_BASE = 29'h04e00000;
localparam [23:0] RTG_DDR_BYTE_SIZE = 24'h800000;
localparam [7:0] MAX_BURST = 8'd64;

reg [5:0] state = ST_IDLE;
reg [3:0] op_r;
reg [15:0] flags_r;
reg [31:0] src_r, dst_r;
reg [15:0] sstride_r, dstride_r;
reg [15:0] width_r, height_r;
reg [31:0] arg0_r, arg1_r, aux0_r, aux1_r;

reg [31:0] row_src, row_dst;
reg [31:0] cur_dst;
reg [31:0] src_total;
reg [31:0] fill_column;
reg [15:0] row_number;
reg        row_last;
reg [14:0] bytes_left;

reg [28:0] read_address;
reg [14:0] read_words_left;
reg [11:0] read_buffer_index;
reg [7:0]  read_chunk_left;

reg [10:0] row_read_address;
wire [63:0] row_read_data;
wire [63:0] row_unused_q_a;
wire row_buffer_write =
	(state == ST_COPY_READ_DATA || state == ST_TEMPLATE_READ_DATA ||
	 state == ST_PLANAR_BIT) &&
	mem_readdatavalid;
reg [63:0] copy_word0, copy_word1;
reg copy_last;	// copy_word0 is the last word of the row buffer
reg [2:0]  copy_buffer_offset;
wire [127:0] copy_pair = {copy_word1, copy_word0};

dpram #(.addr_width(11), .data_width(64)) row_buffer
(
	.clock(clk),
	.address_a(read_buffer_index[10:0]),
	.data_a(mem_readdata),
	.wren_a(row_buffer_write),
	.q_a(row_unused_q_a),
	.address_b(row_read_address),
	.q_b(row_read_data)
);

reg [7:0] pending_be;
reg [63:0] pending_data;
reg [14:0] pending_bytes;
reg abort_pending;

reg [31:0] line_address, line_pixel_address;
reg [15:0] line_long, line_short;
reg [15:0] line_steps_left;
reg [16:0] line_error;
reg        line_x_negative, line_y_negative, line_x_major;
reg  [3:0] line_pixel_left, line_pixel_index;
reg        line_written;    // the write of ST_LINE_WRITE_SEND was taken
reg  [2:0] line_pixel_bytes;
reg [63:0] line_word;
reg [31:0] next_line_address;
reg [16:0] next_line_error;
reg [31:0] pixel_colour;
reg  [1:0] pixel_return;
reg [15:0] template_pixel;
reg [15:0] template_row_bytes;
reg        template_bit;

reg [6:0] palette_write_index;
reg [7:0] palette_read_index;
wire [31:0] palette_read_data;
wire [31:0] palette_unused_q_b;
wire palette_buffer_write =
	(state == ST_PLANAR_PALETTE_DATA) && mem_readdatavalid;

function [31:0] memory_longword;
	input [31:0] value;
	begin
		memory_longword = {value[7:0],value[15:8],value[23:16],value[31:24]};
	end
endfunction

dpram #(.addr_width(8), .data_width(32)) palette_buffer
(
	.clock(clk),
	.address_a(palette_buffer_write ? {palette_write_index,1'b0} : palette_read_index),
	.data_a(memory_longword(mem_readdata[31:0])),
	.wren_a(palette_buffer_write),
	.address_b(palette_buffer_write ? {palette_write_index,1'b0} + 1'b1 : palette_read_index),
	.data_b(memory_longword(mem_readdata[63:32])),
	.wren_b(palette_buffer_write),
	.q_a(palette_read_data),
	.q_b(palette_unused_q_b)
);

reg [3:0] planar_depth;
reg [3:0] planar_plane;
reg [7:0] planar_pen;
reg [11:0] planar_slot_words;
reg [11:0] planar_slot_base;     // planar_plane * planar_slot_words, kept as a running sum
reg [31:0] planar_plane_size;
reg [31:0] planar_source_bytes;
reg [31:0] planar_plane_address;
reg  [2:0] planar_plane_low [0:7];
reg        command_valid;
reg [31:0] dst_span_acc, dst_span_step;
reg [31:0] src_span_acc, src_span_step;
reg [31:0] dst_remaining, src_remaining;
reg [31:0] dst_reverse_start, src_reverse_start;
reg [31:0] plane_span_step;
reg [15:0] dst_span_count, src_span_count, plane_span_count;
reg        barrier_passed;            // the start barrier was answered: that lasts one clock only

wire reverse_rows = flags_r[2];
// The operands stand still from the start on, and three states pass before
// ST_EXECUTE: the magnitudes and the longer axis are registers by then.
reg [15:0] abs_dx, abs_dy, abs_max, abs_min;
reg        dx_major;
always @(posedge clk) begin
	abs_dx   <= aux0_r[15] ? (16'd0 - aux0_r[15:0]) : aux0_r[15:0];
	abs_dy   <= aux1_r[15] ? (16'd0 - aux1_r[15:0]) : aux1_r[15:0];
	dx_major <= abs_dx >= abs_dy;
	abs_max  <= abs_dx >= abs_dy ? abs_dx : abs_dy;
	abs_min  <= abs_dx >= abs_dy ? abs_dy : abs_dx;
end
wire [2:0] descriptor_bpp = {1'b0,flags_r[1:0]} + 3'd1;
function [31:0] pixel_row_bytes;
	input [15:0] pixel_width;
	input [2:0] bytes_per_pixel;
	begin
		case(bytes_per_pixel)
			3'd1: pixel_row_bytes = pixel_width;
			3'd2: pixel_row_bytes = {16'd0,pixel_width} << 1;
			3'd3: pixel_row_bytes = ({16'd0,pixel_width} << 1) + pixel_width;
			default: pixel_row_bytes = {16'd0,pixel_width} << 2;
		endcase
	end
endfunction
function [31:0] plane_total_bytes;
	input [31:0] bytes;
	input [3:0] depth;
	begin
		case(depth)
			4'd1: plane_total_bytes = bytes;
			4'd2: plane_total_bytes = bytes << 1;
			4'd3: plane_total_bytes = (bytes << 1) + bytes;
			4'd4: plane_total_bytes = bytes << 2;
			4'd5: plane_total_bytes = (bytes << 2) + bytes;
			4'd6: plane_total_bytes = (bytes << 2) + (bytes << 1);
			4'd7: plane_total_bytes = (bytes << 3) - bytes;
			4'd8: plane_total_bytes = bytes << 3;
			default: plane_total_bytes = 32'd0;
		endcase
	end
endfunction
// Registers as well: the first use is in ST_VALIDATE, at least one state after the start.
reg [31:0] destination_width;
reg [15:0] source_width;
always @(posedge clk) begin
	destination_width <= pixel_row_bytes(width_r, descriptor_bpp);
	source_width      <= (width_r + 7'd7) >> 3;
end
// One range check for each side serves all operations. What it compares is chosen a
// clock earlier, two states after the start at the latest.
wire       plain_copy = op_r == OP_FILL || op_r == OP_COPY;
reg [31:0] range_dst_width;
reg [15:0] range_src_width;
reg        range_reverse, dst_in_range, src_in_range, planes_in_range;
always @(posedge clk) begin
	range_dst_width <= plain_copy ? {16'd0,width_r} : destination_width;
	range_src_width <= plain_copy ? width_r : source_width;
	range_reverse   <= plain_copy && reverse_rows;
end
wire [31:0] template_destination_width = destination_width;
wire [15:0] template_source_width = source_width;
wire [15:0] planar_row_bytes = source_width;
wire [31:0] planar_destination_width = destination_width;
function [7:0] full_plane_mask;
	input [3:0] depth;
	begin
		case(depth)
			4'd1: full_plane_mask = 8'h01;
			4'd2: full_plane_mask = 8'h03;
			4'd3: full_plane_mask = 8'h07;
			4'd4: full_plane_mask = 8'h0f;
			4'd5: full_plane_mask = 8'h1f;
			4'd6: full_plane_mask = 8'h3f;
			4'd7: full_plane_mask = 8'h7f;
			4'd8: full_plane_mask = 8'hff;
			default: full_plane_mask = 8'd0;
		endcase
	end
endfunction
wire invalid_latched_command =
	(op_r == OP_FILL || op_r == OP_COPY) ?
		(!width_r || !height_r || width_r > 16'd16376 || height_r > 16'd4095) :
	(op_r == OP_LINE) ?
		(abs_dx > 16'd4095 || abs_dy > 16'd4095 ||
		 aux0_r[15:0] == 16'h8000 || aux1_r[15:0] == 16'h8000 ||
		 dst_r >= RTG_DDR_BYTE_SIZE ||
		 (aux1_r[15:0] != 16'd0 && !dstride_r)) :
	(op_r == OP_TEMPLATE) ?
		(!width_r || !height_r || height_r > 16'd4095 ||
		 !sstride_r || !dstride_r || reverse_rows || |flags_r[7:4] ||
		 template_source_width > 16'd16376 ||
		 template_destination_width > 16'd16376 ||
		 sstride_r < template_source_width ||
		 dstride_r < template_destination_width) :
	(op_r == OP_PLANAR) ?
		(!width_r || width_r > 16'd8192 || !height_r || height_r > 16'd4095 ||
		 aux1_r[15:8] == 8'd0 || aux1_r[15:8] > 8'd8 ||
		 aux1_r[7:0] != full_plane_mask(aux1_r[15:8]) ||
		 |flags_r[7:4] || (descriptor_bpp > 1 && aux0_r >= RTG_DDR_BYTE_SIZE) ||
		 (descriptor_bpp > 1 && (aux0_r & 7'd7)) ||
		 !sstride_r || !dstride_r ||
		 planar_row_bytes > 16'd1024 || sstride_r < planar_row_bytes ||
		 dstride_r < planar_destination_width || aux1_r[7:0] == 8'd0) :
		1'b1;

function [28:0] rtg_word_address;
	input [31:0] byte_address;
	begin
		rtg_word_address = RTG_DDR_WORD_BASE + {6'd0, byte_address[22:3]};
	end
endfunction

function [7:0] pattern_byte;
	input [31:0] pattern;
	input [1:0] index;
	begin
		case(index)
			2'd0: pattern_byte = pattern[31:24];
			2'd1: pattern_byte = pattern[23:16];
			2'd2: pattern_byte = pattern[15:8];
			default: pattern_byte = pattern[7:0];
		endcase
	end
endfunction

function [63:0] fill_word;
	input [31:0] pattern;
	input [2:0] first_byte;
	input [14:0] column;
	integer i;
	reg [14:0] pattern_index;
	begin
		fill_word = 64'd0;
		pattern_index = 15'd0;
		for (i = 0; i < 8; i = i + 1) begin
			if (i >= first_byte) begin
				pattern_index = column + i[14:0] - {12'd0,first_byte};
				fill_word[i*8 +: 8] = pattern_byte(pattern, pattern_index[1:0]);
			end
		end
	end
endfunction

function [63:0] copy_word;
	input [127:0] pair;
	input [2:0] source_first;
	input [2:0] destination_first;
	integer i;
	begin
		copy_word = 64'd0;
		for (i = 0; i < 8; i = i + 1)
			if (i >= destination_first)
				copy_word[i*8 +: 8] = pair[(source_first + i - destination_first)*8 +: 8];
	end
endfunction

function [7:0] transfer_be;
	input [2:0] first_byte;
	input [3:0] byte_count;
	integer i;
	begin
		transfer_be = 8'd0;
		for (i = 0; i < 8; i = i + 1)
			if (i >= first_byte && i < first_byte + byte_count)
				transfer_be[i] = 1'b1;
	end
endfunction

function [14:0] bytes_in_word;
	input [31:0] address;
	input [14:0] remaining;
	reg [3:0] available;
	begin
		available = 4'd8 - {1'b0,address[2:0]};
		bytes_in_word = remaining < available ? remaining : available;
	end
endfunction

function [7:0] pixel_byte;
	input [31:0] pixel;
	input [2:0] bytes_per_pixel;
	input [3:0] index;
	reg [31:0] shift;
	begin
		shift = (bytes_per_pixel - index - 1'b1) * 8;
		pixel_byte = pixel[shift +: 8];
	end
endfunction

function [14:0] words_for_bytes;
	input [2:0] first;
	input [15:0] bytes;
	reg [18:0] total;
	begin
		total = {16'd0,first} + {3'd0,bytes} + 19'd7;
		words_for_bytes = total[17:3];
	end
endfunction

function [10:0] buffer_word_index;
	input [14:0] source_bit;
	begin
		buffer_word_index = {2'd0,source_bit[14:6]};
	end
endfunction

function [10:0] planar_buffer_index;
	input [11:0] slot_base;
	input [14:0] source_bit;
	reg [11:0] total;
	begin
		total = slot_base + source_bit[14:6];
		planar_buffer_index = total[10:0];
	end
endfunction

function [11:0] planar_slot_size;
	input [15:0] row_bytes;
	reg [17:0] total;
	begin
		total = {2'd0,row_bytes} + 18'd14;
		planar_slot_size = total[14:3];
	end
endfunction

function [63:0] line_word_modify;
	input [63:0] word_data;
	input [31:0] pixel;
	input [2:0] bytes_per_pixel;
	input [3:0] pixel_index;
	input [2:0] first_byte;
	input [3:0] byte_count;
	integer i;
	begin
		line_word_modify = word_data;
		for (i = 0; i < 8; i = i + 1)
			if (i >= first_byte && i < first_byte + byte_count)
				line_word_modify[i*8 +: 8] =
					pixel_byte(pixel, bytes_per_pixel, pixel_index + i - first_byte);
	end
endfunction

function template_word_bit;
	input [63:0] word_data;
	input [5:0] bit_index;
	reg [5:0] memory_bit;
	begin
		memory_bit = {bit_index[5:3], 3'd0} + (3'd7 - bit_index[2:0]);
		template_word_bit = word_data[memory_bit];
	end
endfunction

function range_ok_span;
	input [31:0] start_address;
	input [31:0] row_span;
	input [31:0] byte_width;
	input         reverse;
	input [31:0] remaining;
	input [31:0] reverse_start;
	begin
		range_ok_span = 1'b0;
		if (start_address < RTG_DDR_BYTE_SIZE) begin
			if (reverse) begin
				if (row_span <= start_address &&
				    byte_width <= RTG_DDR_BYTE_SIZE - reverse_start)
					range_ok_span = 1'b1;
			end else begin
				if (row_span < remaining &&
				    byte_width <= remaining - row_span)
					range_ok_span = 1'b1;
			end
		end
	end
endfunction

task begin_finish;
	begin
		mem_read <= 1'b0;
		mem_write <= 1'b0;
		barrier_req <= 1'b1;
		state <= ST_END_BARRIER;
	end
endtask

always @(posedge clk) begin
	reg [14:0] next_count;
	reg [7:0] next_burst;
	reg [31:0] next_src;

	if (reset) begin
		state <= ST_IDLE;
		line_written <= 1'b0;
		busy <= 1'b0;
		done <= 1'b0;
		error <= 4'd0;
		active_op <= 4'd0;
		barrier_req <= 1'b0;
		mem_read <= 1'b0;
		mem_write <= 1'b0;
		mem_burstcount <= 8'd1;
		abort_pending <= 1'b0;
	end else begin
		mem_read <= mem_read;
		mem_write <= mem_write;

		if (abort && busy)
			abort_pending <= 1'b1;

		case(state)
			ST_IDLE: begin
				busy <= 1'b0;
				mem_read <= 1'b0;
				mem_write <= 1'b0;
				barrier_req <= 1'b0;
				abort_pending <= 1'b0;
				if (start) begin
					op_r <= op;
					flags_r <= flags;
					src_r <= src;
					dst_r <= dst;
					sstride_r <= sstride;
					dstride_r <= dstride;
					width_r <= width;
					height_r <= height;
					arg0_r <= arg0;
					arg1_r <= arg1;
					aux0_r <= aux0;
					aux1_r <= aux1;
					active_op <= op;
					busy <= 1'b1;
					done <= 1'b0;
					error <= 4'd0;

					row_src <= src;
					row_dst <= dst;
					row_number <= 16'd0;
					fill_column <= 32'd0;
					dst_span_acc <= 32'd0;
					dst_span_step <= dstride;
					dst_span_count <= height ? height - 1'b1 : 16'd0;
					src_span_acc <= 32'd0;
					src_span_step <= sstride;
					src_span_count <= height ? height - 1'b1 : 16'd0;
					planar_plane_size <= 32'd0;
					plane_span_step <= sstride;
					plane_span_count <= height;
					barrier_passed <= 1'b0;
					state <= ST_START_BARRIER;
					barrier_req <= 1'b1;
				end
			end

			ST_START_BARRIER: begin
				if (dst_span_count) begin
					if (dst_span_count[0])
						dst_span_acc <= dst_span_acc + dst_span_step;
					dst_span_step <= dst_span_step << 1;
					dst_span_count <= dst_span_count >> 1;
				end
				if (src_span_count) begin
					if (src_span_count[0])
						src_span_acc <= src_span_acc + src_span_step;
					src_span_step <= src_span_step << 1;
					src_span_count <= src_span_count >> 1;
				end
				if (plane_span_count) begin
					if (plane_span_count[0])
						planar_plane_size <= planar_plane_size + plane_span_step;
					plane_span_step <= plane_span_step << 1;
					plane_span_count <= plane_span_count >> 1;
				end
				// the answer may come before the sizes are known, or after
				if (barrier_ack) begin
					barrier_req <= 1'b0;
					barrier_passed <= 1'b1;
				end
				if ((barrier_ack || barrier_passed) && !dst_span_count &&
				    !src_span_count && !plane_span_count) begin
					planar_source_bytes <= plane_total_bytes(planar_plane_size, aux1_r[11:8]);
					state <= ST_VALIDATE;
				end
			end

			ST_VALIDATE: begin
				command_valid <= !invalid_latched_command;
				dst_remaining <= RTG_DDR_BYTE_SIZE - dst_r;
				src_remaining <= RTG_DDR_BYTE_SIZE - src_r;
				dst_reverse_start <= dst_r - dst_span_acc;
				src_reverse_start <= src_r - src_span_acc;
				state <= ST_VALIDATE_RANGE;
			end

			ST_VALIDATE_RANGE: begin
				dst_in_range <= range_ok_span(dst_r, dst_span_acc, range_dst_width, range_reverse,
				                              dst_remaining, dst_reverse_start);
				src_in_range <= range_ok_span(src_r, src_span_acc, range_src_width, range_reverse,
				                              src_remaining, src_reverse_start);
				planes_in_range <= src_r < RTG_DDR_BYTE_SIZE &&
				    planar_source_bytes <= src_remaining &&
				    (descriptor_bpp == 1 || aux0_r <= RTG_DDR_BYTE_SIZE - 32'd1024);
				state <= ST_VALIDATE_RESULT;
			end

			ST_VALIDATE_RESULT: begin
				case(op_r)
					OP_FILL:
						command_valid <= command_valid && dst_in_range;
					OP_COPY, OP_TEMPLATE:
						command_valid <= command_valid && dst_in_range && src_in_range;
					OP_PLANAR:
						command_valid <= command_valid && dst_in_range && planes_in_range;
					default:;
				endcase
				state <= ST_EXECUTE;
			end

			ST_EXECUTE: begin
				row_last <= (height_r == 16'd1);
				if (!command_valid) begin
					error <= 4'd1;
					state <= ST_ERROR;
				end else if (op_r == OP_FILL) begin
					cur_dst <= row_dst;
					bytes_left <= width_r[14:0];
					state <= ST_FILL_PREP;
				end else if (op_r == OP_COPY) begin
					cur_dst <= row_dst;
					bytes_left <= width_r[14:0];
					next_src = row_src & 32'hfffffff8;
					read_address <= rtg_word_address(next_src);
					read_words_left <= (row_src[2:0] + width_r[14:0] + 7'd7) >> 3;
					read_buffer_index <= 12'd0;
					state <= ST_COPY_READ_CMD;
				end else if (op_r == OP_LINE) begin
					line_long <= abs_max;
					line_short <= abs_min;
					line_x_major <= dx_major;
					line_x_negative <= aux0_r[15];
					line_y_negative <= aux1_r[15];
					line_error <= abs_max >> 1;
					line_steps_left <= abs_max;
					line_address <= dst_r;
					line_pixel_bytes <= {1'b0,flags_r[1:0]} + 3'd1;
					pixel_colour <= arg0_r;
					pixel_return <= 2'd0;
					state <= ST_LINE_INIT;
				end else if (op_r == OP_TEMPLATE) begin
					row_src <= src_r;
					row_dst <= dst_r;
					row_number <= 16'd0;
					template_row_bytes <= template_source_width;
					line_pixel_bytes <= descriptor_bpp;
					state <= ST_TEMPLATE_ROW_INIT;
				end else begin
					row_src <= src_r;
					row_dst <= dst_r;
					row_number <= 16'd0;
					line_pixel_bytes <= descriptor_bpp;
					planar_depth <= aux1_r[11:8];
					planar_slot_words <= planar_slot_size(planar_row_bytes);
					palette_write_index <= 7'd0;
					if (descriptor_bpp == 1) begin
						state <= ST_PLANAR_ROW_INIT;
					end else begin
						read_address <= rtg_word_address(aux0_r);
						read_words_left <= 15'd128;
						state <= ST_PLANAR_PALETTE_CMD;
					end
				end
			end

			ST_FILL_PREP: begin
				if (abort_pending) begin
					error <= 4'd4;
					state <= ST_ERROR;
				end else if (!bytes_left) begin
					if (row_last)
						begin_finish();
					else begin
						row_number <= row_number + 1'b1;
						row_last <= (row_number + 2'd2 >= height_r);
						row_dst <= reverse_rows ? row_dst - dstride_r : row_dst + dstride_r;
						cur_dst <= reverse_rows ? row_dst - dstride_r : row_dst + dstride_r;
						bytes_left <= width_r[14:0];
						fill_column <= 32'd0;
					end
				end else begin
					next_count = bytes_in_word(cur_dst, bytes_left);
					pending_bytes <= next_count;
					pending_be <= transfer_be(cur_dst[2:0], next_count[3:0]);
					pending_data <= fill_word(arg0_r, cur_dst[2:0], fill_column);
					mem_address <= rtg_word_address(cur_dst);
					mem_burstcount <= 8'd1;
					state <= ST_FILL_SEND;
				end
			end

			ST_FILL_SEND: begin
				mem_write <= 1'b1;
				mem_writedata <= pending_data;
				mem_byteenable <= pending_be;
				if (mem_write && !mem_waitrequest) begin
					mem_write <= 1'b0;
					cur_dst <= cur_dst + pending_bytes;
					fill_column <= fill_column + pending_bytes;
					bytes_left <= bytes_left - pending_bytes;
					state <= ST_FILL_PREP;
				end
			end

			ST_COPY_READ_CMD: begin
				if (abort_pending) begin
					error <= 4'd4;
					state <= ST_ERROR;
				end else if (!read_words_left) begin
					src_total <= row_src[2:0];
					cur_dst <= row_dst;
					bytes_left <= width_r[14:0];
					state <= ST_COPY_PREP;
				end else begin
					next_burst = read_words_left > {7'd0,MAX_BURST} ?
					             MAX_BURST : read_words_left[7:0];
					mem_address <= read_address;
					mem_burstcount <= next_burst;
					read_chunk_left <= next_burst;
					mem_read <= 1'b1;
					state <= ST_COPY_READ_DATA;
				end
			end

			ST_COPY_READ_DATA: begin
				if (!read_chunk_left)
					mem_read <= 1'b0;
				else if (mem_read && !mem_waitrequest)
					mem_read <= 1'b0;

				if (mem_readdatavalid) begin
					read_buffer_index <= read_buffer_index + 1'b1;
					read_words_left <= read_words_left - 1'b1;
					read_chunk_left <= read_chunk_left - 1'b1;
					read_address <= read_address + 1'b1;
					if (read_chunk_left == 8'd1)
						state <= ST_COPY_READ_CMD;
				end
			end

			ST_COPY_PREP: begin
				if (abort_pending) begin
					error <= 4'd4;
					state <= ST_ERROR;
				end else if (!bytes_left) begin
					if (row_last)
						begin_finish();
					else begin
						row_number <= row_number + 1'b1;
						row_last <= (row_number + 2'd2 >= height_r);
						row_src <= reverse_rows ? row_src - sstride_r : row_src + sstride_r;
						row_dst <= reverse_rows ? row_dst - dstride_r : row_dst + dstride_r;
						next_src = (reverse_rows ? row_src - sstride_r : row_src + sstride_r) & 32'hfffffff8;
						read_address <= rtg_word_address(next_src);
						next_src = reverse_rows ? row_src - sstride_r : row_src + sstride_r;
						read_words_left <= (next_src[2:0] + width_r[14:0] + 7'd7) >> 3;
						read_buffer_index <= 12'd0;
						state <= ST_COPY_READ_CMD;
					end
				end else begin
					copy_buffer_offset <= src_total[2:0];
					row_read_address <= src_total[13:3];
					state <= ST_COPY_LOAD0;
				end
			end

			ST_COPY_LOAD0: begin
				copy_word1 <= 64'd0;	// ST_COPY_LOAD2 loads it, if there is a second word
				copy_last <= row_read_address == 11'd2047;
				if (row_read_address != 11'd2047)
					row_read_address <= row_read_address + 1'b1;
				state <= ST_COPY_LOAD1;
			end

			ST_COPY_LOAD1: begin
				copy_word0 <= row_read_data;
				state <= copy_last ? ST_COPY_PACK : ST_COPY_LOAD2;
			end

			ST_COPY_LOAD2: begin
				copy_word1 <= row_read_data;
				state <= ST_COPY_PACK;
			end

			ST_COPY_PACK: begin
				next_count = bytes_in_word(cur_dst, bytes_left);
				pending_bytes <= next_count;
				pending_be <= transfer_be(cur_dst[2:0], next_count[3:0]);
				pending_data <= copy_word(copy_pair, copy_buffer_offset,
				                         cur_dst[2:0]);
				mem_address <= rtg_word_address(cur_dst);
				mem_burstcount <= 8'd1;
				state <= ST_COPY_SEND;
			end

			ST_COPY_SEND: begin
				mem_write <= 1'b1;
				mem_writedata <= pending_data;
				mem_byteenable <= pending_be;
				if (mem_write && !mem_waitrequest) begin
					mem_write <= 1'b0;
					cur_dst <= cur_dst + pending_bytes;
					src_total <= src_total + pending_bytes;
					bytes_left <= bytes_left - pending_bytes;
					state <= ST_COPY_PREP;
				end
			end

			ST_LINE_INIT: begin
				if (abort_pending) begin
					error <= 4'd4;
					state <= ST_ERROR;
				end else if (line_address >= RTG_DDR_BYTE_SIZE ||
				             line_pixel_bytes > RTG_DDR_BYTE_SIZE - line_address) begin
					error <= 4'd1;
					state <= ST_ERROR;
				end else begin
					line_pixel_address <= line_address;
					line_pixel_left <= line_pixel_bytes;
					line_pixel_index <= 4'd0;
					state <= ST_LINE_READ_CMD;
				end
			end

			ST_LINE_READ_CMD: begin
				mem_address <= rtg_word_address(line_pixel_address);
				mem_burstcount <= 8'd1;
				mem_read <= 1'b1;
				state <= ST_LINE_READ_DATA;
			end

			ST_LINE_READ_DATA: begin
				if (mem_read && !mem_waitrequest)
					mem_read <= 1'b0;
				if (mem_readdatavalid) begin
					line_word <= mem_readdata;
					state <= ST_LINE_WRITE_PREP;
				end
			end

			ST_LINE_WRITE_PREP: begin
				next_count = bytes_in_word(line_pixel_address, line_pixel_left);
				pending_bytes <= next_count;
				pending_be <= transfer_be(line_pixel_address[2:0], next_count[3:0]);
				pending_data <= line_word_modify(line_word, pixel_colour, line_pixel_bytes,
				                                  line_pixel_index,
				                                  line_pixel_address[2:0],
				                                  next_count[3:0]);
				mem_address <= rtg_word_address(line_pixel_address);
				mem_burstcount <= 8'd1;
				state <= ST_LINE_WRITE_SEND;
			end

			ST_LINE_WRITE_SEND: begin
				// The counters move a clock after the write is taken: waitrequest comes
				// through two arbiters and is too late to enable them.
				mem_write <= !line_written;
				mem_writedata <= pending_data;
				mem_byteenable <= pending_be;
				if (mem_write && !mem_waitrequest) begin
					mem_write <= 1'b0;
					line_written <= 1'b1;
				end
				if (line_written) begin
					line_written <= 1'b0;
					line_pixel_address <= line_pixel_address + pending_bytes;
					line_pixel_left <= line_pixel_left - pending_bytes[3:0];
					line_pixel_index <= line_pixel_index + pending_bytes[3:0];
					state <= line_pixel_left == pending_bytes ?
					         (pixel_return == 2'd1 ? ST_TEMPLATE_NEXT :
					          pixel_return == 2'd2 ? ST_PLANAR_NEXT : ST_LINE_NEXT_PIXEL) :
					         ST_LINE_READ_CMD;
				end
			end

			ST_LINE_NEXT_PIXEL: begin
				next_line_address = line_address;
				next_line_error = line_error + line_short;
				if (line_x_major) begin
					next_line_address = line_x_negative ?
						next_line_address - line_pixel_bytes :
						next_line_address + line_pixel_bytes;
					if (next_line_error >= line_long) begin
						next_line_error = next_line_error - line_long;
						next_line_address = line_y_negative ?
							next_line_address - dstride_r :
							next_line_address + dstride_r;
					end
				end else begin
					next_line_address = line_y_negative ?
						next_line_address - dstride_r :
						next_line_address + dstride_r;
					if (next_line_error >= line_long) begin
						next_line_error = next_line_error - line_long;
						next_line_address = line_x_negative ?
							next_line_address - line_pixel_bytes :
							next_line_address + line_pixel_bytes;
					end
				end
				line_address <= next_line_address;
				line_error <= next_line_error;

				if (line_steps_left == 16'd0)
					begin_finish();
				else begin
					line_steps_left <= line_steps_left - 1'b1;
					state <= ST_LINE_INIT;
				end
			end

			ST_TEMPLATE_ROW_INIT: begin
				if (abort_pending) begin
					error <= 4'd4;
					state <= ST_ERROR;
				end else begin
					next_src = row_src & 32'hfffffff8;
					read_address <= rtg_word_address(next_src);
					read_words_left <= words_for_bytes(row_src[2:0],
					                                  template_row_bytes);
					read_buffer_index <= 12'd0;
					state <= ST_TEMPLATE_READ_CMD;
				end
			end

			ST_TEMPLATE_READ_CMD: begin
				if (!read_words_left) begin
					template_pixel <= 16'd0;
					state <= ST_TEMPLATE_PIXEL;
				end else begin
					next_burst = read_words_left > {7'd0,MAX_BURST} ?
					             MAX_BURST : read_words_left[7:0];
					mem_address <= read_address;
					mem_burstcount <= next_burst;
					read_chunk_left <= next_burst;
					mem_read <= 1'b1;
					state <= ST_TEMPLATE_READ_DATA;
				end
			end

			ST_TEMPLATE_READ_DATA: begin
				if (mem_read && !mem_waitrequest)
					mem_read <= 1'b0;
				if (mem_readdatavalid) begin
					read_buffer_index <= read_buffer_index + 1'b1;
					read_words_left <= read_words_left - 1'b1;
					read_chunk_left <= read_chunk_left - 1'b1;
					read_address <= read_address + 1'b1;
					if (read_chunk_left == 8'd1)
						state <= ST_TEMPLATE_READ_CMD;
				end
			end

			ST_TEMPLATE_PIXEL: begin
				if (template_pixel >= width_r) begin
					if (row_last)
						begin_finish();
					else begin
						row_number <= row_number + 1'b1;
						row_last <= (row_number + 2'd2 >= height_r);
						row_src <= row_src + sstride_r;
						row_dst <= row_dst + dstride_r;
						state <= ST_TEMPLATE_ROW_INIT;
					end
				end else begin
					src_total <= {row_src[2:0],3'b000} + template_pixel;
					row_read_address <= buffer_word_index(
						{row_src[2:0],3'b000} + template_pixel);
					state <= ST_TEMPLATE_LOAD0;
				end
			end

			ST_TEMPLATE_LOAD0: begin
				state <= ST_TEMPLATE_LOAD1;
			end

			ST_TEMPLATE_LOAD1: begin
				template_bit <= template_word_bit(row_read_data, src_total[5:0]);
				state <= ST_TEMPLATE_DECIDE;
			end

			ST_TEMPLATE_DECIDE: begin
				if (abort_pending) begin
					error <= 4'd4;
					state <= ST_ERROR;
				end else if (!template_bit && flags_r[3]) begin
					template_pixel <= template_pixel + 1'b1;
					state <= ST_TEMPLATE_PIXEL;
				end else begin
					line_pixel_address <= row_dst +
						pixel_row_bytes(template_pixel, line_pixel_bytes);
					line_pixel_left <= line_pixel_bytes;
					line_pixel_index <= 4'd0;
					pixel_colour <= template_bit ? arg0_r : arg1_r;
					pixel_return <= 2'd1;
					state <= ST_LINE_READ_CMD;
				end
			end

			ST_TEMPLATE_NEXT: begin
				template_pixel <= template_pixel + 1'b1;
				state <= ST_TEMPLATE_PIXEL;
			end

			ST_PLANAR_PALETTE_CMD: begin
				if (!read_words_left) begin
					read_words_left <= 15'd0;
					state <= ST_PLANAR_ROW_INIT;
				end else begin
					next_burst = read_words_left > {7'd0,MAX_BURST} ?
					             MAX_BURST : read_words_left[7:0];
					mem_address <= read_address;
					mem_burstcount <= next_burst;
					read_chunk_left <= next_burst;
					mem_read <= 1'b1;
					state <= ST_PLANAR_PALETTE_DATA;
				end
			end

			ST_PLANAR_PALETTE_DATA: begin
				if (mem_read && !mem_waitrequest)
					mem_read <= 1'b0;
				if (mem_readdatavalid) begin
					palette_write_index <= palette_write_index + 1'b1;
					read_words_left <= read_words_left - 1'b1;
					read_chunk_left <= read_chunk_left - 1'b1;
					read_address <= read_address + 1'b1;
					if (read_chunk_left == 8'd1)
						state <= ST_PLANAR_PALETTE_CMD;
				end
			end

			ST_PLANAR_ROW_INIT: begin
				if (abort_pending) begin
					error <= 4'd4;
					state <= ST_ERROR;
				end else begin
					planar_plane <= 4'd0;
					planar_slot_base <= 12'd0;
					planar_plane_address <= row_src;
					state <= ST_PLANAR_PLANE_CMD;
				end
			end

			ST_PLANAR_PLANE_CMD: begin
				if (planar_plane >= planar_depth) begin
					template_pixel <= 16'd0;
					state <= ST_PLANAR_PIXEL;
				end else begin
					next_src = planar_plane_address;
					planar_plane_low[planar_plane] <= planar_plane_address[2:0];
					read_address <= rtg_word_address(next_src & 32'hfffffff8);
					read_words_left <= words_for_bytes(next_src[2:0],
					                                  planar_row_bytes);
					read_buffer_index <= planar_slot_base;
					state <= ST_PLANAR_PLANE_DATA;
				end
			end

			ST_PLANAR_PLANE_DATA: begin
				if (!read_words_left) begin
					planar_plane_address <= planar_plane_address + planar_plane_size;
					planar_plane <= planar_plane + 1'b1;
					planar_slot_base <= planar_slot_base + planar_slot_words;
					state <= ST_PLANAR_PLANE_CMD;
				end else begin
					next_burst = read_words_left > {7'd0,MAX_BURST} ?
					             MAX_BURST : read_words_left[7:0];
					mem_address <= read_address;
					mem_burstcount <= next_burst;
					read_chunk_left <= next_burst;
					mem_read <= 1'b1;
					state <= ST_PLANAR_BIT;
				end
			end

			ST_PLANAR_BIT: begin
				if (mem_read && !mem_waitrequest)
					mem_read <= 1'b0;
				if (mem_readdatavalid) begin
					read_buffer_index <= read_buffer_index + 1'b1;
					read_words_left <= read_words_left - 1'b1;
					read_chunk_left <= read_chunk_left - 1'b1;
					read_address <= read_address + 1'b1;
					if (read_chunk_left == 8'd1)
						state <= ST_PLANAR_PLANE_DATA;
				end
			end

			ST_PLANAR_PIXEL: begin
				if (template_pixel >= width_r) begin
					if (row_last)
						begin_finish();
					else begin
						row_number <= row_number + 1'b1;
						row_last <= (row_number + 2'd2 >= height_r);
						row_src <= row_src + sstride_r;
						row_dst <= row_dst + dstride_r;
						state <= ST_PLANAR_ROW_INIT;
					end
				end else begin
					planar_plane <= 4'd0;
					planar_slot_base <= 12'd0;
					planar_pen <= 8'd0;
					state <= ST_PLANAR_BIT_LOAD;
				end
			end

			ST_PLANAR_BIT_LOAD: begin
				next_src = {29'd0,planar_plane_low[planar_plane]} << 3;
				next_src = next_src + template_pixel;
				src_total <= next_src[14:0];
				row_read_address <= planar_buffer_index(planar_slot_base,
				                                        next_src[14:0]);
				state <= ST_PLANAR_BIT_WAIT;
			end

			ST_PLANAR_BIT_WAIT: begin
				state <= ST_PLANAR_BIT_DECIDE;
			end

			ST_PLANAR_BIT_DECIDE: begin
				if (template_word_bit(row_read_data, src_total[5:0]))
					planar_pen[planar_plane] <= 1'b1;
				if (planar_plane + 1'b1 >= planar_depth) begin
					if (descriptor_bpp == 1) begin
						pixel_colour <= {24'd0, planar_pen |
						    ((template_word_bit(row_read_data, src_total[5:0])) ?
						     (8'd1 << planar_plane) : 8'd0)};
						line_pixel_address <= row_dst +
							pixel_row_bytes(template_pixel, descriptor_bpp);
						line_pixel_left <= descriptor_bpp;
						line_pixel_index <= 4'd0;
						pixel_return <= 2'd2;
						state <= ST_LINE_READ_CMD;
					end else begin
						palette_read_index <= planar_pen |
						    ((template_word_bit(row_read_data, src_total[5:0])) ?
						     (8'd1 << planar_plane) : 8'd0);
						state <= ST_PLANAR_PALETTE_READ;
					end
				end else begin
					planar_plane <= planar_plane + 1'b1;
					planar_slot_base <= planar_slot_base + planar_slot_words;
					state <= ST_PLANAR_BIT_LOAD;
				end
			end

			ST_PLANAR_PALETTE_READ: begin
				state <= ST_PLANAR_PALETTE_WAIT;
			end

			ST_PLANAR_PALETTE_WAIT: begin
				pixel_colour <= palette_read_data;
				line_pixel_address <= row_dst +
					pixel_row_bytes(template_pixel, descriptor_bpp);
				line_pixel_left <= descriptor_bpp;
				line_pixel_index <= 4'd0;
				pixel_return <= 2'd2;
				state <= ST_LINE_READ_CMD;
			end

			ST_PLANAR_NEXT: begin
				template_pixel <= template_pixel + 1'b1;
				state <= ST_PLANAR_PIXEL;
			end

			ST_END_BARRIER: begin
				mem_read <= 1'b0;
				mem_write <= 1'b0;
				barrier_req <= 1'b1;
				if (barrier_ack) begin
					barrier_req <= 1'b0;
					state <= ST_FINISH;
				end
			end

			ST_FINISH: begin
				busy <= 1'b0;
				done <= 1'b1;
				barrier_req <= 1'b0;
				state <= ST_IDLE;
			end

			ST_ERROR: begin
				mem_read <= 1'b0;
				mem_write <= 1'b0;
				barrier_req <= 1'b1;
				if (barrier_ack) begin
					barrier_req <= 1'b0;
					busy <= 1'b0;
					done <= 1'b1;
					abort_pending <= 1'b0;
					state <= ST_IDLE;
				end
			end
			default: state <= ST_IDLE;
		endcase
	end
end

endmodule
