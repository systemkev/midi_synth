module voice (
    // system
    input  logic              clk,
    input  logic              rst,
    input  logic              sample_tick,

    // note & pitch control
    input  logic [6:0]        midi_input,
    input  logic [6:0]        velocity,
    input  logic              note_on_pulse,
    input  logic              note_off_pulse,
    input  logic [15:0]       glide_time,
    input  logic [13:0]       pitch_bend,
    input  logic signed [15:0] detune,      

    // LFOs & modulation matrix
    input  logic signed [15:0] lfo1_wave,
    input  logic [15:0]        lfo1_cutoff_depth,
    input  logic signed [15:0] lfo2_wave,
    input  logic [15:0]        lfo2_amp_depth,

    // oscillator & mixer base parameters
    input  logic [15:0]       pw1_base,
    input  logic [15:0]       pw2_base,
    input  logic [15:0]       vco1_x,
    input  logic [15:0]       vco1_y,
    input  logic [15:0]       vco2_x,
    input  logic [15:0]       vco2_y,
    input  logic [15:0]       vco1_gain,
    input  logic [15:0]       vco2_gain,
    input  logic [15:0]       noise_gain,
    input  logic [15:0]       noise_count,

    // filter base parameters
    input  logic [15:0]       cutoff_base,
    input  logic [15:0]       reso_base,
    input  logic [15:0]       env_depth,
    input  logic [1:0]        filter_mode,

    // filter ADSR parameters
    input  logic [6:0]       attack_f,
    input  logic [6:0]       decay_f,
    input  logic [6:0]       sustain_f,
    input  logic [6:0]       release_f,

    // amplitude ADSR parameters
    input  logic [6:0]       attack_a,
    input  logic [6:0]       decay_a,
    input  logic [6:0]       sustain_a,
    input  logic [6:0]       release_a,

    // amplitude & panning base parameters
    input  logic [15:0]       gain_base,
    input  logic [15:0]       base_pan,

    // outputs 
    output logic signed [23:0] l_aud,           
    output logic signed [23:0] r_aud,            
    output logic               vld,
    output logic               synth_idle
);

    logic [31:0] midi_note_lut [0:127];
 
    initial begin 
        $readmemh("mem/midi_phase_inc.mem", midi_note_lut);
    end 

    logic [6:0]  midi_note;
    logic [31:0] freq_inc;
    logic [31:0] freq_inc_read;

    always_ff @(posedge clk) begin 
        freq_inc_read <= midi_note_lut[midi_note];
        freq_inc <= freq_inc_read;
    end 

    always_ff @(posedge clk) begin 
        if (rst) begin 
            midi_note <= 64;
        end else begin 
            if (note_on_pulse) begin
                midi_note <= midi_input;
            end 
        end 
    end 

    logic signed [23:0] sine_1, pulse_1, triangle_1, saw_1;
    logic signed [23:0] sine_2, pulse_2, triangle_2, saw_2;
    logic osc1_vld, osc2_vld;

    vco vco_1 (
        .clk         (clk),
        .rst         (rst),
        .sample_tick (sample_tick),
        .freq_inc    (freq_inc),
        .pw          (pw1_base), 
        .osc_sin     (sine_1),
        .osc_pulse   (pulse_1),
        .osc_saw     (saw_1),
        .osc_tri     (triangle_1),
        .osc_vld     (osc1_vld),
        .sync        ()
    );

    vco vco_2 (
        .clk         (clk),
        .rst         (rst),
        .sample_tick (sample_tick),
        .freq_inc    (freq_inc),
        .pw          (pw2_base),
        .osc_sin     (sine_2),
        .osc_pulse   (pulse_2),
        .osc_saw     (saw_2),
        .osc_tri     (triangle_2),
        .osc_vld     (osc2_vld),
        .sync        ()
    );

    logic signed [23:0] noise;

    noise u_noise (
        .clk       (clk),
        .rst       (rst),
        .osc_noise (noise),
        .count     (noise_count)
    );

    logic signed [23:0] vco_mix_out;
    logic vco_mix_vld;

    vco_mixer u_vco_mixer (
        .clk            (clk),
        .rst            (rst),
        .vco_vld        (osc1_vld),
        .vco1_sine      (sine_1),
        .vco1_saw       (saw_1),
        .vco1_pulse     (pulse_1),
        .vco1_triangle  (triangle_1),
        .vco2_sine      (sine_2),
        .vco2_saw       (saw_2),
        .vco2_pulse     (pulse_2),
        .vco2_triangle  (triangle_2),
        .noise          (noise),
        .vco1_x         (vco1_x), 
        .vco1_y         (vco1_y), 
        .vco2_x         (vco2_x), 
        .vco2_y         (vco2_y), 
        .vco1_gain      (vco1_gain),
        .vco2_gain      (vco2_gain),
        .noise_gain     (noise_gain),
        .audio_vld      (vco_mix_vld),
        .audio_out      (vco_mix_out)
    );

    logic [15:0] amp_env; 
    logic amp_env_idle;

    adsr u_amp_adsr (
        .clk            (clk),
        .rst            (rst),

        .attack         (attack_a),
        .decay          (decay_a),
        .sustain        (sustain_a),
        .release_i      (release_a),

        .note_on_pulse  (note_on_pulse),
        .note_off_pulse (note_off_pulse),
        .sample_tick    (sample_tick),

        .env_out        (amp_env),
        .synth_idle     (amp_env_idle)
    );

    logic [15:0] cutoff_mod;
    logic [15:0] vca_gain;

    voice_mod_controls u_mod_controls (
        .clk            (clk),
        .rst            (rst),
        .sample_tick    (sample_tick),

        .cutoff_base    (cutoff_base),
        .cutoff_lfo     (lfo1_wave),
        .cutoff_depth   (lfo1_cutoff_depth),

        .amp_env        (amp_env),
        .volume         (gain_base),
        .amp_lfo        (lfo2_wave),
        .amp_depth      (lfo2_amp_depth),

        .cutoff_out     (cutoff_mod),
        .gain_out       (vca_gain)
    );

    logic vcf_out_vld;
    logic signed [23:0] vcf_out;

    vcf vcf_1 (
        .clk           (clk),
        .rst           (rst),
        .audio_in_vld  (vco_mix_vld),
        .audio_in      (vco_mix_out),
        .cutoff        (cutoff_mod),
        .resonance     (reso_base),
        .filter_mode   (filter_mode),
        .audio_out_vld (vcf_out_vld),
        .audio_out     (vcf_out)
    );

    logic signed [23:0] vca_out;
    logic vca_out_vld;
    vca vca_1 (
        .clk           (clk),
        .rst           (rst),
        .audio_in_vld  (vcf_out_vld),
        .audio_in      (vcf_out),
        .gain          (vca_gain),
        .audio_out_vld (vca_out_vld),
        .audio_out     (vca_out)
    );

    assign l_aud = vca_out; 
    assign r_aud = vca_out; 
    assign vld = vca_out_vld; 
    assign synth_idle = amp_env_idle;

endmodule