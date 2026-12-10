`default_nettype none

module voice_mod_controls (
    input  wire               clk,
    input  wire               rst,
    input  wire               sample_tick,

    // LFO 1 -> cutoff
    input  wire [15:0]        cutoff_base,
    input  wire signed [15:0] cutoff_lfo,
    input  wire [15:0]        cutoff_depth,

    // ADSR × volume × LFO 2 tremolo
    input  wire [15:0]        amp_env,
    input  wire [15:0]        volume,
    input  wire signed [15:0] amp_lfo,
    input  wire [15:0]        amp_depth,

    output logic [15:0]       cutoff_out,
    output logic [15:0]       gain_out
);

    logic signed [32:0] cutoff_product;
    logic signed [17:0] cutoff_sum;
    logic [15:0] cutoff_next;

    logic [15:0] amp_lfo_unipolar;
    logic [31:0] tremolo_product;
    logic [15:0] tremolo_next;

    logic [31:0] env_volume_product;
    logic [15:0] env_volume_r;

    logic [15:0] tremolo_r;
    logic [31:0] gain_product;

    // lfo 1: bipolar triangle moves cutoff above/below its base value
    assign cutoff_product = 33'(
        $signed(cutoff_lfo) * $signed({1'b0, cutoff_depth})
    );

    assign cutoff_sum = $signed({1'b0, cutoff_base}) +
                        (cutoff_product >>> 16);

    always_comb begin
        if (cutoff_sum < 18'sd0)
            cutoff_next = 16'd0;
        else if (cutoff_sum > 18'sd65535)
            cutoff_next = 16'hFFFF;
        else
            cutoff_next = cutoff_sum[15:0];
    end

    // turn LFO 2 from bipolar (-32767..32767) into unipolar (0..65535)
    assign amp_lfo_unipolar = $unsigned(amp_lfo) + 16'h8000;

    // depth = 0 means no tremolo 
    assign tremolo_product = 32'(
        $unsigned(amp_lfo_unipolar) * $unsigned(amp_depth)
    );

    assign tremolo_next = (16'hFFFF - amp_depth) +
                          tremolo_product[31:16];

    // ADSR * manual volume
    assign env_volume_product = 32'(
        $unsigned(amp_env) * $unsigned(volume)
    );

    // then apply tremolo
    assign gain_product = 32'(
        $unsigned(env_volume_r) * $unsigned(tremolo_r)
    );

    always_ff @(posedge clk) begin
        if (rst) begin
            cutoff_out   <= '0;
            env_volume_r <= '0;
            tremolo_r    <= 16'hFFFF;
            gain_out     <= '0;
        end else if (sample_tick) begin
            cutoff_out   <= cutoff_next;
            env_volume_r <= env_volume_product[31:16];
            tremolo_r    <= tremolo_next;
            gain_out     <= gain_product[31:16];
        end
    end

endmodule

`default_nettype wire