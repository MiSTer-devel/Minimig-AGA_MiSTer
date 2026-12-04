/********************************************/
/* toccata_volume.v                         */
/* Toccata sound volume attenuation         */
/*                                          */
/* 2022-2023, ranzbak@gmail.com             */
/********************************************/

module toccata_volume (
    input  wire                clk,
    input  wire                rst,
    input  wire signed  [15:0] audio_in_left,
    input  wire signed  [15:0] audio_in_right,
    input  wire         [5:0]  attenuation_left,
    input  wire                mute_left,
    input  wire         [5:0]  attenuation_right,
    input  wire                mute_right,
    output logic signed [15:0] audio_out_left,
    output logic signed [15:0] audio_out_right
);

function automatic signed [31:0] attenuation_factor(input [5:0] level);
    case (level)
        6'd00: attenuation_factor = 32'sd32768;
        6'd01: attenuation_factor = 32'sd27553;
        6'd02: attenuation_factor = 32'sd23167;
        6'd03: attenuation_factor = 32'sd19479;
        6'd04: attenuation_factor = 32'sd16378;
        6'd05: attenuation_factor = 32'sd13771;
        6'd06: attenuation_factor = 32'sd11579;
        6'd07: attenuation_factor = 32'sd9736;
        6'd08: attenuation_factor = 32'sd8186;
        6'd09: attenuation_factor = 32'sd6883;
        6'd10: attenuation_factor = 32'sd5787;
        6'd11: attenuation_factor = 32'sd4866;
        6'd12: attenuation_factor = 32'sd4091;
        6'd13: attenuation_factor = 32'sd3439;
        6'd14: attenuation_factor = 32'sd2891;
        6'd15: attenuation_factor = 32'sd2430;
        6'd16: attenuation_factor = 32'sd2043;
        6'd17: attenuation_factor = 32'sd1717;
        6'd18: attenuation_factor = 32'sd1443;
        6'd19: attenuation_factor = 32'sd1213;
        6'd20: attenuation_factor = 32'sd1019;
        6'd21: attenuation_factor = 32'sd856;
        6'd22: attenuation_factor = 32'sd719;
        6'd23: attenuation_factor = 32'sd604;
        6'd24: attenuation_factor = 32'sd507;
        6'd25: attenuation_factor = 32'sd426;
        6'd26: attenuation_factor = 32'sd358;
        6'd27: attenuation_factor = 32'sd301;
        6'd28: attenuation_factor = 32'sd253;
        6'd29: attenuation_factor = 32'sd212;
        6'd30: attenuation_factor = 32'sd178;
        6'd31: attenuation_factor = 32'sd149;
        6'd32: attenuation_factor = 32'sd125;
        6'd33: attenuation_factor = 32'sd105;
        6'd34: attenuation_factor = 32'sd88;
        6'd35: attenuation_factor = 32'sd73;
        6'd36: attenuation_factor = 32'sd61;
        6'd37: attenuation_factor = 32'sd51;
        6'd38: attenuation_factor = 32'sd42;
        6'd39: attenuation_factor = 32'sd35;
        6'd40: attenuation_factor = 32'sd29;
        6'd41: attenuation_factor = 32'sd24;
        6'd42: attenuation_factor = 32'sd20;
        6'd43: attenuation_factor = 32'sd16;
        6'd44: attenuation_factor = 32'sd13;
        6'd45: attenuation_factor = 32'sd10;
        6'd46: attenuation_factor = 32'sd8;
        6'd47: attenuation_factor = 32'sd6;
        6'd48: attenuation_factor = 32'sd5;
        6'd49: attenuation_factor = 32'sd4;
        6'd50: attenuation_factor = 32'sd3;
        6'd51: attenuation_factor = 32'sd2;
        6'd52: attenuation_factor = 32'sd1;
        default: attenuation_factor = 32'sd0;
    endcase
endfunction

// Apply volume control using LUT and clock
always_ff @(posedge clk) begin
    if (rst) begin
        // Hold the output nutral during reset
        audio_out_left <= 'h0000;
        audio_out_right <= 'h0000;
    end else begin
        // Using inferred DSP blocks to do volume calculations
        if (mute_left) begin
            audio_out_left <= 'h0000;
        end else begin
            audio_out_left <= 16'(($signed(audio_in_left) * attenuation_factor(attenuation_left)) >>> 15);
        end
        if (mute_right) begin
            audio_out_right <= 'h0000;
        end else begin
            audio_out_right <= 16'(($signed(audio_in_right) * attenuation_factor(attenuation_right)) >>> 15);
        end
    end
end

endmodule
