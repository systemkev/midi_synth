`default_nettype none

module vco_mixer (
    input  wire  clk,
    input  wire  rst,

    // VCO 1 waveforms (signed Q1.23)
    input  wire  vco_vld,
    input  wire  signed [23:0] vco1_sine,
    input  wire  signed [23:0] vco1_saw,
    input  wire  signed [23:0] vco1_pulse,
    input  wire  signed [23:0] vco1_triangle,

    // VCO 2 waveforms (signed Q1.23)
    input  wire  signed [23:0] vco2_sine,
    input  wire  signed [23:0] vco2_saw,
    input  wire  signed [23:0] vco2_pulse,
    input  wire  signed [23:0] vco2_triangle,

    // LFSR noise (signed Q1.23)
    input  wire  signed [23:0] noise,

    // VCO 1 morph controls
    input  wire  [15:0] vco1_x,
    input  wire  [15:0] vco1_y,

    // VCO 2 morph controls
    input  wire  [15:0] vco2_x,
    input  wire  [15:0] vco2_y,

    // Independent mixer gain controls
    input  wire  [15:0] vco1_gain,
    input  wire  [15:0] vco2_gain,
    input  wire  [15:0] noise_gain,

    // Mixed audio output (signed Q1.23)
    output logic audio_vld,
    output logic signed [23:0] audio_out
);

    localparam logic signed [23:0] MAX_VAL = {1'b0, 23'('1)};
    localparam logic signed [23:0] MIN_VAL = {1'b1, 23'('0)};

    logic signed [23:0] vco1_sine_r, vco1_saw_r, vco1_pulse_r, vco1_triangle_r;
    logic signed [23:0] vco2_sine_r, vco2_saw_r, vco2_pulse_r, vco2_triangle_r;

    logic signed [23:0] noise_r;

    logic [15:0] vco1_x_r, vco1_x_rr, vco1_y_r, vco1_y_rr;
    logic [15:0] vco2_x_r, vco2_x_rr, vco2_y_r, vco2_y_rr;

    logic [15:0] vco1_gain_r, vco2_gain_r;
    logic [15:0] noise_gain_r;

    logic [16:0] vco1_xy_weight_1; // XY
    logic [16:0] vco1_xy_weight_2; // X(1-Y)
    logic [16:0] vco1_xy_weight_3; // (1-X)Y
    logic [16:0] vco1_xy_weight_4; // (1-X)(1-Y)

    logic [16:0] vco2_xy_weight_1; // XY
    logic [16:0] vco2_xy_weight_2; // X(1-Y)
    logic [16:0] vco2_xy_weight_3; // (1-X)Y
    logic [16:0] vco2_xy_weight_4; // (1-X)(1-Y)

    logic signed [25:0] sin_mult_0, saw_mult_0, pulse_mult_0, tri_mult_0;   // Q1.25
    logic signed [25:0] sin_mult_1, saw_mult_1, pulse_mult_1, tri_mult_1;   // Q1.25

    logic signed [23:0] vco1_mix, vco2_mix;

    logic signed [24:0] vco1_w_gain, vco2_w_gain, noise_w_gain;

    logic signed [26:0] mixed_res;

    assign mixed_res = (27'(vco1_w_gain) + vco2_w_gain + noise_w_gain) >>> 2;

    typedef enum logic [2:0] { 
        IDLE, MULT_1, MULT_2, MIX_1, GAIN, MIX_2
    } state_t;
    state_t state; 

    always_ff @(posedge clk) begin 
        if (rst) begin 
            state           <= IDLE;
            vco1_sine_r     <= '0;
            vco1_saw_r      <= '0;
            vco1_pulse_r    <= '0;
            vco1_triangle_r <= '0;
            vco2_sine_r     <= '0;
            vco2_saw_r      <= '0;
            vco2_pulse_r    <= '0;
            vco2_triangle_r <= '0;
            noise_r         <= '0;
            vco1_x_r        <= '0;
            vco1_y_r        <= '0;
            vco2_x_r        <= '0;
            vco2_y_r        <= '0;
            vco1_gain_r     <= '0;
            vco2_gain_r     <= '0;
            noise_gain_r    <= '0;
            audio_out       <= '0;
            audio_vld       <= 1'b0;
        end else begin 
            audio_vld <= 1'b0;

            case (state)
                IDLE : begin 
                    if (vco_vld) begin 
                        vco1_sine_r     <= vco1_sine;
                        vco1_saw_r      <= vco1_saw;
                        vco1_pulse_r    <= vco1_pulse;
                        vco1_triangle_r <= vco1_triangle;
                        vco2_sine_r     <= vco2_sine;
                        vco2_saw_r      <= vco2_saw;
                        vco2_pulse_r    <= vco2_pulse;
                        vco2_triangle_r <= vco2_triangle;
                        noise_r         <= noise;
                        vco1_x_r        <= vco1_x;
                        vco1_x_rr       <= ~vco1_x;
                        vco1_y_r        <= vco1_y;
                        vco1_y_rr       <= ~vco1_y;
                        vco2_x_r        <= vco2_x;
                        vco2_x_rr       <= ~vco2_x;
                        vco2_y_r        <= vco2_y;
                        vco2_y_rr       <= ~vco2_y;
                        vco1_gain_r     <= vco1_gain;
                        vco2_gain_r     <= vco2_gain;
                        noise_gain_r    <= noise_gain;

                        state <= MULT_1;
                    end 
                end 

                MULT_1 : begin 
                    vco1_xy_weight_1 <= 32'(vco1_x_r  * vco1_y_r)  >>> 16;
                    vco1_xy_weight_2 <= 32'(vco1_x_r  * vco1_y_rr) >>> 16;
                    vco1_xy_weight_3 <= 32'(vco1_x_rr * vco1_y_r)  >>> 16;
                    vco1_xy_weight_4 <= 32'(vco1_x_rr * vco1_y_rr) >>> 16;

                    vco2_xy_weight_1 <= 32'(vco2_x_r  * vco2_y_r)  >>> 16;
                    vco2_xy_weight_2 <= 32'(vco2_x_r  * vco2_y_rr) >>> 16;
                    vco2_xy_weight_3 <= 32'(vco2_x_rr * vco2_y_r)  >>> 16;
                    vco2_xy_weight_4 <= 32'(vco2_x_rr * vco2_y_rr) >>> 16;

                    state <= MULT_2;
                end

                MULT_2 : begin 
                    sin_mult_0   <= 42'(vco1_sine_r     * $signed({1'b0, vco1_xy_weight_1})) >>> 14;
                    saw_mult_0   <= 42'(vco1_saw_r      * $signed({1'b0, vco1_xy_weight_2})) >>> 14;
                    pulse_mult_0 <= 42'(vco1_pulse_r    * $signed({1'b0, vco1_xy_weight_3})) >>> 14;
                    tri_mult_0   <= 42'(vco1_triangle_r * $signed({1'b0, vco1_xy_weight_4})) >>> 14;

                    sin_mult_1   <= 42'(vco2_sine_r     * $signed({1'b0, vco2_xy_weight_1})) >>> 14;
                    saw_mult_1   <= 42'(vco2_saw_r      * $signed({1'b0, vco2_xy_weight_2})) >>> 14;
                    pulse_mult_1 <= 42'(vco2_pulse_r    * $signed({1'b0, vco2_xy_weight_3})) >>> 14;
                    tri_mult_1   <= 42'(vco2_triangle_r * $signed({1'b0, vco2_xy_weight_4})) >>> 14;

                    state <= MIX_1;
                end 

                MIX_1 : begin 
                    vco1_mix    <= (28'(sin_mult_0) + (28'(saw_mult_0)) + (28'(pulse_mult_0)) + (28'(tri_mult_0))) >>> 2;
                    vco2_mix    <= (28'(sin_mult_1) + (28'(saw_mult_1)) + (28'(pulse_mult_1)) + (28'(tri_mult_1))) >>> 2;

                    state <= GAIN;
                end

                GAIN : begin 
                    vco1_w_gain  <= (41'(vco1_mix * $signed({1'b0, vco1_gain_r }))) >>> 16;
                    vco2_w_gain  <= (41'(vco2_mix * $signed({1'b0, vco2_gain_r }))) >>> 16;
                    noise_w_gain <= (41'(noise_r  * $signed({1'b0, noise_gain_r}))) >>> 16;

                    state <= MIX_2;
                end 

                MIX_2 : begin 
                    audio_vld <= 1'b1;
                    audio_out <= (mixed_res >= MAX_VAL)? MAX_VAL :
                                 (mixed_res <= MIN_VAL)? MIN_VAL : mixed_res;

                    state <= IDLE;
                end 

                default : begin 
                    state <= IDLE;
                end

            endcase 
        end 
    end 

endmodule

`default_nettype wire