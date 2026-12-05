`default_nettype none

module adsr (
    input  wire        clk,
    input  wire        rst,

    input  wire [6:0]  attack,
    input  wire [6:0]  decay,
    input  wire [6:0]  sustain,
    input  wire [6:0]  release_i,

    input  wire        note_on_pulse,
    input  wire        note_off_pulse,
    input  wire        sample_tick,

    output logic [15:0] env_out,
    output logic        synth_idle
);

    parameter logic [21:0] MAX_ACC_VAL = {16'hFFFF, 6'b0};

    typedef enum logic [2:0] {
        IDLE, ATTACK, DECAY, SUSTAIN, RELEASE
    } state_t;

    state_t state;

    logic [21:0] accumulator;
    logic [6:0]  attack_r, decay_r, sustain_r, release_r;
    logic        note_on_sticky, note_off_sticky;

    logic [21:0] attack_step, decay_step, release_step;
    logic [21:0] sustain_level;

    // rates are logarithmically spaced 
    // at a 96 kHz sample tick ---
    //   control 0: immediate
    //   control 1: ~2 ms 
    //   control 64: ~132 ms
    //   control 96: ~1.12 s
    //   control 127: ~8.74 s
    function automatic logic [21:0] time_step_lut(
        input logic [6:0] time_control
    );
        begin
            case (time_control)
            7'd0: time_step_lut = 22'd0;
            7'd1: time_step_lut = 22'd21845;
            7'd2: time_step_lut = 22'd20439;
            7'd3: time_step_lut = 22'd19124;
            7'd4: time_step_lut = 22'd17893;
            7'd5: time_step_lut = 22'd16741;
            7'd6: time_step_lut = 22'd15664;
            7'd7: time_step_lut = 22'd14655;
            7'd8: time_step_lut = 22'd13712;
            7'd9: time_step_lut = 22'd12830;
            7'd10: time_step_lut = 22'd12004;
            7'd11: time_step_lut = 22'd11231;
            7'd12: time_step_lut = 22'd10509;
            7'd13: time_step_lut = 22'd9832;
            7'd14: time_step_lut = 22'd9199;
            7'd15: time_step_lut = 22'd8607;
            7'd16: time_step_lut = 22'd8053;
            7'd17: time_step_lut = 22'd7535;
            7'd18: time_step_lut = 22'd7050;
            7'd19: time_step_lut = 22'd6596;
            7'd20: time_step_lut = 22'd6172;
            7'd21: time_step_lut = 22'd5774;
            7'd22: time_step_lut = 22'd5403;
            7'd23: time_step_lut = 22'd5055;
            7'd24: time_step_lut = 22'd4730;
            7'd25: time_step_lut = 22'd4425;
            7'd26: time_step_lut = 22'd4141;
            7'd27: time_step_lut = 22'd3874;
            7'd28: time_step_lut = 22'd3625;
            7'd29: time_step_lut = 22'd3391;
            7'd30: time_step_lut = 22'd3173;
            7'd31: time_step_lut = 22'd2969;
            7'd32: time_step_lut = 22'd2778;
            7'd33: time_step_lut = 22'd2599;
            7'd34: time_step_lut = 22'd2432;
            7'd35: time_step_lut = 22'd2275;
            7'd36: time_step_lut = 22'd2129;
            7'd37: time_step_lut = 22'd1992;
            7'd38: time_step_lut = 22'd1864;
            7'd39: time_step_lut = 22'd1744;
            7'd40: time_step_lut = 22'd1631;
            7'd41: time_step_lut = 22'd1526;
            7'd42: time_step_lut = 22'd1428;
            7'd43: time_step_lut = 22'd1336;
            7'd44: time_step_lut = 22'd1250;
            7'd45: time_step_lut = 22'd1170;
            7'd46: time_step_lut = 22'd1094;
            7'd47: time_step_lut = 22'd1024;
            7'd48: time_step_lut = 22'd958;
            7'd49: time_step_lut = 22'd896;
            7'd50: time_step_lut = 22'd839;
            7'd51: time_step_lut = 22'd785;
            7'd52: time_step_lut = 22'd734;
            7'd53: time_step_lut = 22'd687;
            7'd54: time_step_lut = 22'd643;
            7'd55: time_step_lut = 22'd601;
            7'd56: time_step_lut = 22'd563;
            7'd57: time_step_lut = 22'd527;
            7'd58: time_step_lut = 22'd493;
            7'd59: time_step_lut = 22'd461;
            7'd60: time_step_lut = 22'd431;
            7'd61: time_step_lut = 22'd403;
            7'd62: time_step_lut = 22'd378;
            7'd63: time_step_lut = 22'd353;
            7'd64: time_step_lut = 22'd330;
            7'd65: time_step_lut = 22'd309;
            7'd66: time_step_lut = 22'd289;
            7'd67: time_step_lut = 22'd271;
            7'd68: time_step_lut = 22'd253;
            7'd69: time_step_lut = 22'd237;
            7'd70: time_step_lut = 22'd222;
            7'd71: time_step_lut = 22'd207;
            7'd72: time_step_lut = 22'd194;
            7'd73: time_step_lut = 22'd182;
            7'd74: time_step_lut = 22'd170;
            7'd75: time_step_lut = 22'd159;
            7'd76: time_step_lut = 22'd149;
            7'd77: time_step_lut = 22'd139;
            7'd78: time_step_lut = 22'd130;
            7'd79: time_step_lut = 22'd122;
            7'd80: time_step_lut = 22'd114;
            7'd81: time_step_lut = 22'd107;
            7'd82: time_step_lut = 22'd100;
            7'd83: time_step_lut = 22'd93;
            7'd84: time_step_lut = 22'd87;
            7'd85: time_step_lut = 22'd82;
            7'd86: time_step_lut = 22'd76;
            7'd87: time_step_lut = 22'd72;
            7'd88: time_step_lut = 22'd67;
            7'd89: time_step_lut = 22'd63;
            7'd90: time_step_lut = 22'd59;
            7'd91: time_step_lut = 22'd55;
            7'd92: time_step_lut = 22'd51;
            7'd93: time_step_lut = 22'd48;
            7'd94: time_step_lut = 22'd45;
            7'd95: time_step_lut = 22'd42;
            7'd96: time_step_lut = 22'd39;
            7'd97: time_step_lut = 22'd37;
            7'd98: time_step_lut = 22'd34;
            7'd99: time_step_lut = 22'd32;
            7'd100: time_step_lut = 22'd30;
            7'd101: time_step_lut = 22'd28;
            7'd102: time_step_lut = 22'd26;
            7'd103: time_step_lut = 22'd25;
            7'd104: time_step_lut = 22'd23;
            7'd105: time_step_lut = 22'd22;
            7'd106: time_step_lut = 22'd20;
            7'd107: time_step_lut = 22'd19;
            7'd108: time_step_lut = 22'd18;
            7'd109: time_step_lut = 22'd17;
            7'd110: time_step_lut = 22'd15;
            7'd111: time_step_lut = 22'd14;
            7'd112: time_step_lut = 22'd14;
            7'd113: time_step_lut = 22'd13;
            7'd114: time_step_lut = 22'd12;
            7'd115: time_step_lut = 22'd11;
            7'd116: time_step_lut = 22'd10;
            7'd117: time_step_lut = 22'd10;
            7'd118: time_step_lut = 22'd9;
            7'd119: time_step_lut = 22'd9;
            7'd120: time_step_lut = 22'd8;
            7'd121: time_step_lut = 22'd7;
            7'd122: time_step_lut = 22'd7;
            7'd123: time_step_lut = 22'd7;
            7'd124: time_step_lut = 22'd6;
            7'd125: time_step_lut = 22'd6;
            7'd126: time_step_lut = 22'd5;
            7'd127: time_step_lut = 22'd5;
                default: time_step_lut = 22'd0;
            endcase
        end
    endfunction

    function automatic logic [21:0] sustain_level_from_ctl(
        input logic [6:0] sustain_control
    );
        logic [15:0] level_16;
        begin
            level_16 = {
                sustain_control,
                sustain_control,
                sustain_control[6:5]
            };
            sustain_level_from_ctl = {level_16, 6'b0};
        end
    endfunction

    assign attack_step  = time_step_lut(attack_r);
    assign decay_step   = time_step_lut(decay_r);
    assign release_step = time_step_lut(release_r);
    assign sustain_level = sustain_level_from_ctl(sustain_r);

    assign synth_idle = (state == IDLE);
    assign env_out    = accumulator[21:6];

    always_ff @(posedge clk) begin
        if (rst) begin
            state           <= IDLE;
            accumulator     <= '0;
            attack_r        <= '0;
            decay_r         <= '0;
            sustain_r       <= '0;
            release_r       <= '0;
            note_on_sticky  <= 1'b0;
            note_off_sticky <= 1'b0;

        end else if (sample_tick) begin
            if (note_on_sticky || note_on_pulse) begin
                attack_r        <= attack;
                decay_r         <= decay;
                sustain_r       <= sustain;
                release_r       <= release_i;
                note_on_sticky  <= 1'b0;
                note_off_sticky <= 1'b0;

                if (attack == 7'd0) begin
                    if (decay == 7'd0) begin
                        accumulator <= sustain_level_from_ctl(sustain);
                        state       <= SUSTAIN;
                    end else begin
                        accumulator <= MAX_ACC_VAL;
                        state       <= DECAY;
                    end
                end else begin
                    accumulator <= '0;
                    state       <= ATTACK;
                end

            end else if (note_off_sticky || note_off_pulse) begin
                note_on_sticky  <= 1'b0;
                note_off_sticky <= 1'b0;

                if ((state == IDLE) || (release_r == 7'd0)) begin
                    state       <= IDLE;
                    accumulator <= '0;
                end else begin
                    state <= RELEASE;
                end

            end else begin
                case (state)
                    IDLE: begin
                        accumulator     <= '0;
                        attack_r        <= '0;
                        decay_r         <= '0;
                        sustain_r       <= '0;
                        release_r       <= '0;
                        note_off_sticky <= 1'b0;
                    end

                    ATTACK: begin
                        if ({1'b0, accumulator} + {1'b0, attack_step}
                            >= {1'b0, MAX_ACC_VAL}) begin
                            if (decay_r == 7'd0) begin
                                accumulator <= sustain_level;
                                state       <= SUSTAIN;
                            end else begin
                                accumulator <= MAX_ACC_VAL;
                                state       <= DECAY;
                            end
                        end else begin
                            accumulator <= accumulator + attack_step;
                        end
                    end

                    DECAY: begin
                        if ((decay_r == 7'd0) ||
                            ({1'b0, accumulator} <=
                             ({1'b0, sustain_level} + {1'b0, decay_step}))) begin
                            accumulator <= sustain_level;
                            state       <= SUSTAIN;
                        end else begin
                            accumulator <= accumulator - decay_step;
                        end
                    end

                    SUSTAIN: begin
                        // sustainnnnn
                    end

                    RELEASE: begin
                        if ((release_r == 7'd0) ||
                            ({1'b0, accumulator} <= {1'b0, release_step})) begin
                            state       <= IDLE;
                            accumulator <= '0;
                        end else begin
                            accumulator <= accumulator - release_step;
                        end
                    end

                    default: begin
                        state       <= IDLE;
                        accumulator <= '0;
                    end
                endcase
            end

        end else if (note_on_pulse) begin
            note_on_sticky <= 1'b1;
        end else if (note_off_pulse) begin
            note_off_sticky <= 1'b1;
        end
    end

endmodule

`default_nettype wire