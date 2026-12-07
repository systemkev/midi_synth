
`default_nettype none

module top_level (
    input  wire clk_100mhz,
    input  wire rst_bttn,
    input  wire uart_rx,

    output logic uart_tx,

    output logic I2S2_MCLK,
    output logic I2S2_SCLK,
    output logic I2S2_LRCLK,
    output logic I2S2_SDIN
);

    logic sys_clk;

    logic mmcm_locked;
    logic rst;
    
    assign rst = rst_bttn | ~mmcm_locked;

    logic sample_tick;

    // sys_clk = ~98.298 MHz
    clk_wiz_0 clk_wiz (
        .clk_in1  (clk_100mhz),
        .clk_out1 (sys_clk),
        .clk_out2 (),
        .reset    (rst_bttn),
        .locked   (mmcm_locked)
    );

    logic [7:0] uart_byte;
    logic uart_vld;

    uart_rx uart_receiver (
        .i_clk   (sys_clk),
        .i_rst   (rst),
        .i_rx    (uart_rx),
        .o_data  (uart_byte),
        .o_valid (uart_vld)
    );

    logic midi_valid;
    logic [7:0] midi_status;
    logic [3:0] midi_channel;
    logic [7:0] midi_data1;
    logic [7:0] midi_data2;
    
    midi_parser u_midi_parser (
        .clk          (sys_clk),
        .rst          (rst),
        .byte_vld     (uart_vld),
        .byt          (uart_byte),
        .midi_valid   (midi_valid),
        .midi_status  (midi_status),
        .midi_channel (midi_channel),
        .midi_data1   (midi_data1),
        .midi_data2   (midi_data2)
    );  

    logic        param_write;
    logic [7:0]  param_addr;
    logic [15:0] param_data;

    midi_cc_decoder u_midi_cc_decoder (
        .clk          (sys_clk),
        .rst          (rst),
        .midi_valid   (midi_valid),
        .midi_status  (midi_status),
        .midi_data1   (midi_data1),
        .midi_data2   (midi_data2),
        .param_write  (param_write),
        .param_addr   (param_addr),
        .param_data   (param_data)
    );

    logic [15:0] k1_knob_val;
    logic [15:0] k2_knob_val;
    logic [15:0] k3_knob_val;
    logic [15:0] k4_knob_val;
    logic [15:0] k5_knob_val;
    logic [15:0] k6_knob_val;
    logic [15:0] k7_knob_val;
    logic [15:0] k8_knob_val;

    parameter_manager u_param_mgr (
        .clk             (sys_clk),
        .rst             (rst),

        // Parameter write interface
        .param_write     (param_write),
        .param_addr      (param_addr),
        .param_data      (param_data),

        .k1_knob_val     (k1_knob_val),
        .k2_knob_val     (k2_knob_val),
        .k3_knob_val     (k3_knob_val),
        .k4_knob_val     (k4_knob_val),
        .k5_knob_val     (k5_knob_val),
        .k6_knob_val     (k6_knob_val),
        .k7_knob_val     (k7_knob_val),
        .k8_knob_val     (k8_knob_val)
    );

    // uart_tx #(
    //     .CLK_HZ (98_297_872),
    //     .BAUD   (115_200)
    // ) u_debug_uart (
    //     .i_clk   (sys_clk),
    //     .i_rst   (rst),

    //     .i_valid (uart_vld),
    //     .i_data  (uart_byte),

    //     .o_ready (),
    //     .o_tx    (uart_tx),
    //     .o_done  ()
    // );

    localparam int NUM_VOICES = 2;

    logic midi_is_note_on; 
    logic midi_event_vld; 

    assign midi_event_vld  = midi_valid && (midi_status == 8'h90 || midi_status == 8'h80);
    assign midi_is_note_on = midi_status == 8'h90 && midi_data2 != 8'h0;

    logic [NUM_VOICES-1:0] voice_idle;
    logic [NUM_VOICES-1:0] voice_note_on;
    logic [NUM_VOICES-1:0] voice_note_off;

    logic [NUM_VOICES-1:0][6:0] voice_note;
    logic [NUM_VOICES-1:0][6:0] voice_velocity;

    logic signed [NUM_VOICES-1:0][23:0] audio_out;

    voice_allocator #(
        .NUM_VOICES     (NUM_VOICES)
    ) (
        .clk            (sys_clk),
        .rst            (rst),

        .midi_event_vld (midi_event_vld),
        .midi_is_note_on(midi_is_note_on),

        .midi_note      (midi_data1),
        .midi_velocity  (midi_data2),

        .voice_idle     (voice_idle),

        .voice_note_on  (voice_note_on),
        .voice_note_off (voice_note_off),

        .voice_note     (voice_note),
        .voice_velocity (voice_velocity)
    );

    logic midi_pad_on;
    logic [2:0] pad_channel;

    assign midi_pad_on = midi_valid && (midi_status == 8'h99) && (midi_data1[7:4] == 4'h2);

    always_ff @(posedge sys_clk) begin
        if (rst) begin
            pad_channel <= 3'h0;
        end else begin
            if (midi_pad_on) begin 
                case (midi_data1[3:0]) 
                    4'h4 : begin 
                        pad_channel <= 3'h4;
                    end 

                    4'h5 : begin 
                        pad_channel <= 3'h5;
                    end

                    4'h6 : begin
                        pad_channel <= 3'h6;
                    end

                    4'h7 : begin 
                        pad_channel <= 3'h7;
                    end

                    4'h8 : begin 
                        pad_channel <= 3'h0;
                    end

                    4'h9 : begin 
                        pad_channel <= 3'h1;
                    end

                    4'hA : begin 
                        pad_channel <= 3'h2;
                    end

                    4'hB : begin 
                        pad_channel <= 3'h3;
                    end
                endcase 
            end 
        end
    end

    logic [15:0] pw1_base, pw2_base;
    logic [15:0] vco1_x, vco1_y, vco2_x, vco2_y, vco1_gain, vco2_gain, noise_gain, noise_count;
    logic [15:0] cutoff_base, reso_base, env_depth;
    logic [1:0]  filter_mode;
    logic [6:0]  attack_a, decay_a, sustain_a, release_a;

    always_ff @(posedge sys_clk) begin
        if (rst) begin
            vco1_x      <= '0;
            vco1_y      <= '0;
            vco2_x      <= '0;
            vco2_y      <= '0;
            vco1_gain   <= '1;
            vco2_gain   <= '1;
            noise_gain  <= '0;
            noise_count <= '0;
            attack_a    <= '0;
            decay_a     <= '0;
            sustain_a   <= '1;
            release_a   <= '0;
            cutoff_base <= '0;
            reso_base   <= '0;
            env_depth   <= '0;
            filter_mode <= '0;
        end else begin
            case (pad_channel)
                4'h0 : begin 
                    vco1_x      <= {k1_knob_val, 9'b0};
                    vco1_y      <= {k2_knob_val, 9'b0};
                    vco2_x      <= {k3_knob_val, 9'b0};
                    vco2_y      <= {k4_knob_val, 9'b0};
                    vco1_gain   <= {k5_knob_val, 9'b0};
                    vco2_gain   <= {k6_knob_val, 9'b0};
                    noise_gain  <= {k7_knob_val, 9'b0};
                    noise_count <= {k8_knob_val, 9'b0};
                end 

                4'h1 : begin 
                    attack_a    <= k1_knob_val;
                    decay_a     <= k2_knob_val;
                    sustain_a   <= k3_knob_val;
                    release_a   <= k4_knob_val;
                    // attack_f    <= k5_knob_val;
                    // decay_f     <= k6_knob_val;
                    // sustain_f   <= k7_knob_val;
                    // release_f   <= k8_knob_val;
                end 

                4'h2 : begin 
                    cutoff_base <= {k1_knob_val, 9'b0};
                    reso_base   <= {k2_knob_val, 9'b0};
                    env_depth   <= {k3_knob_val, 9'b0};
                    filter_mode <= k4_knob_val[15:14];
                    // attack_f    <= k5_knob_val;
                    // decay_f     <= k6_knob_val;
                    // sustain_f   <= k7_knob_val;
                    // release_f   <= k8_knob_val;
                end 
            endcase 
        end
    end


    generate 
        for (genvar i = 0; i < NUM_VOICES; i++) begin 
            voice (
                // system
                .clk            (sys_clk),
                .rst            (rst),
                .sample_tick    (sample_tick),

                // note & pitch control
                .midi_input     (voice_note[i]),
                .velocity       (voice_velocity[i]),
                .note_on_pulse  (voice_note_on[i]),
                .note_off_pulse (voice_note_off[i]),
                .glide_time     (),
                .pitch_bend     (),
                .detune         (),

                // LFOs & modulation matrix
                .lfo1_rate      (),
                .wave1_sel      (),
                .lfo1_depth     (),
                .lfo2_rate      (),
                .wave2_sel      (),
                .lfo2_depth     (),

                // oscillator & mixer base parameters
                .pw1_base       (16'h8000),
                .pw2_base       (16'h8000),
                .vco1_x         (vco1_x),
                .vco1_y         (vco1_y),
                .vco2_x         (vco2_x),
                .vco2_y         (vco2_y),
                .vco1_gain      (vco1_gain),
                .vco2_gain      (vco2_gain),
                .noise_gain     (noise_gain),
                .noise_count    (noise_count),

                // filter base parameters
                .cutoff_base    (),
                .reso_base      (),
                .env_depth      (),
                .filter_mode    (),

                // filter ADSR parameters
                .attack_f       (),
                .decay_f        (),
                .sustain_f      (),
                .release_f      (),

                // amplitude ADSR parameters
                .attack_a       (attack_a),
                .decay_a        (decay_a),
                .sustain_a      (sustain_a),
                .release_a      (release_a),

                // amplitude & panning base parameters
                .gain_base      (),
                .base_pan       (),

                // outputs
                .l_aud          (audio_out[i]),
                .r_aud          (),
                .vld            (),
                .synth_idle     (voice_idle[i])
            );


        end 
    endgenerate 
    
    // // Capture 512 consecutive samples, then transmit at 115200 baud.
    // // Packet: 4-byte header + 512 * 9 bytes (3 signed 24-bit signals).

    // localparam logic [31:0] SYNC_WORD = 32'hA55AC33C;
    // typedef enum logic [1:0] {CAPTURE, HEADER, LOAD, SEND} debug_state_t;

    // (* ram_style = "block" *) logic [71:0] debug_mem [0:511];
    // logic [71:0] tx_word;
    // logic [8:0] wr_addr, rd_addr;
    // logic [1:0] header_idx;
    // logic [3:0] byte_idx;
    // logic [7:0] tx_data;
    // logic tx_ready;
    // debug_state_t debug_state;

    // wire tx_valid = (debug_state == HEADER || debug_state == SEND);

    // assign tx_data = (debug_state == HEADER) ?
    //     SYNC_WORD[31 - 8*header_idx -: 8] :
    //     tx_word[71 - 8*byte_idx -: 8];

    // always_ff @(posedge sys_clk) begin
    //     if (rst) begin
    //         debug_state <= CAPTURE;
    //         wr_addr <= 0;
    //         rd_addr <= 0;
    //         header_idx <= 0;
    //         byte_idx <= 0;
    //         tx_word <= 0;
    //     end else begin
    //         case (debug_state)
    //             CAPTURE: if (sample_tick) begin
    //                 debug_mem[wr_addr] <= {vco_mix_out, 24'sd0, vca_out};
    //                 //debug_mem[wr_addr] <= {vcf_in, vcf_out, vca_out};
    //                 if (wr_addr == 9'd511) begin
    //                     wr_addr <= 0;
    //                     header_idx <= 0;
    //                     debug_state <= HEADER;
    //                 end else wr_addr <= wr_addr + 1'b1;
    //             end

    //             HEADER: if (tx_ready) begin
    //                 if (header_idx == 2'd3) begin
    //                     rd_addr <= 0;
    //                     debug_state <= LOAD;
    //                 end else header_idx <= header_idx + 1'b1;
    //             end

    //             LOAD: begin
    //                 tx_word <= debug_mem[rd_addr];
    //                 byte_idx <= 0;
    //                 debug_state <= SEND;
    //             end

    //             SEND: if (tx_ready) begin
    //                 if (byte_idx == 4'd8) begin
    //                     if (rd_addr == 9'd511) debug_state <= CAPTURE;
    //                     else begin
    //                         rd_addr <= rd_addr + 1'b1;
    //                         debug_state <= LOAD;
    //                     end
    //                 end else byte_idx <= byte_idx + 1'b1;
    //             end
    //         endcase
    //     end
    // end

    // uart_tx #(.CLK_HZ(98_297_872), .BAUD(115_200)) u_debug_uart (
    //     .i_clk(sys_clk), .i_rst(rst), .i_valid(tx_valid),
    //     .i_data(tx_data), .o_ready(tx_ready), .o_tx(uart_tx), .o_done()
    // );

    logic signed [23:0] audio_final;

    assign audio_final = ($signed({audio_out[0][23], audio_out[0]}) + $signed({audio_out[1][23], audio_out[1]})) >>> 1;

    // I2S transmitter
    i2s_transmitter i2s_tx (
        .clk          (sys_clk),
        .rst          (rst),

        .left_sample  (audio_final),
        .right_sample (audio_final),
        .sample_valid (1'b1),
        .sample_ready (sample_tick),

        .i2s_mclk     (I2S2_MCLK),
        .i2s_sclk     (I2S2_SCLK),
        .i2s_lrclk    (I2S2_LRCLK),
        .i2s_sdout    (I2S2_SDIN)
    );


endmodule

`default_nettype wire
