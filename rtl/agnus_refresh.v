// refresh dma channel (for compatibility)


module agnus_refresh
(
	input	clk,
	input	[8:0] hpos,
	output	dma
);

//dma request
reg slot;
always @(posedge clk)
	case (hpos[8:1])
		8'h04   : slot <= 1'b1;
		8'h06   : slot <= 1'b1;
		8'h08   : slot <= 1'b1;
		8'h0A   : slot <= 1'b1;
		default : slot <= 1'b0;
	endcase

assign dma = slot & hpos[0];


endmodule

