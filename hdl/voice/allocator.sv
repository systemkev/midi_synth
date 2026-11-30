`default_nettype none

module voice_allocator #(
    parameter NUM_VOICES     = 4
) (
    input  logic clk,
    input  logic rst,

    input  logic midi_event_vld,
    input  logic midi_is_note_on,

    input  logic [6:0] midi_note,
    input  logic [6:0] midi_velocity,

    input  logic [NUM_VOICES-1:0] voice_idle,

    output logic [NUM_VOICES-1:0] voice_note_on,
    output logic [NUM_VOICES-1:0] voice_note_off,

    output logic [NUM_VOICES-1:0][6:0] voice_note,
    output logic [NUM_VOICES-1:0][6:0] voice_velocity
);

    localparam int VOICE_BITS = (NUM_VOICES > 1) ? $clog2(NUM_VOICES) : 1;

    logic [NUM_VOICES-1:0][31:0] age;

    logic [31:0] counter;

    always_ff @(posedge clk) begin : age_counter
        if (rst) begin 
            counter <= '0;
        end else if (midi_event_vld && midi_is_note_on) begin
            counter <= counter + 1; 
        end 
    end : age_counter

    logic [VOICE_BITS-1:0] oldest_voice;
    logic [VOICE_BITS-1:0] selected_voice;
    logic [31:0]           oldest_age;

    always_comb begin : select_a_voice
        oldest_voice = '0;
        oldest_age   = age[0];

        for (int i = 1; i < NUM_VOICES; i++) begin
            if (age[i] < oldest_age) begin
                oldest_age   = age[i];
                oldest_voice = VOICE_BITS'(i);
            end
        end

        selected_voice = oldest_voice;

        for (int i = 0; i < NUM_VOICES; i++) begin
            if (voice_idle[i]) begin
                selected_voice = VOICE_BITS'(i);
            end
        end
    end : select_a_voice

    always_ff @(posedge clk) begin : drive_notes
        if (rst) begin 
            age            <= '0;
            voice_note     <= '0;
            voice_velocity <= '0;
            voice_note_on  <= '0;
            voice_note_off <= '0;
        end else begin 

            voice_note_on  <= '0;
            voice_note_off <= '0; 

            if (midi_event_vld) begin
                if (midi_is_note_on) begin 
                    age[selected_voice]            <= counter;
                    voice_note[selected_voice]     <= midi_note;
                    voice_velocity[selected_voice] <= midi_velocity;
                    voice_note_on[selected_voice]  <= 1'b1;
                end else begin 
                    // midi_is_note_on == 0 (off)
                    for (int i = 0; i < NUM_VOICES; i++) begin 
                        if (!voice_idle[i] && voice_note[i] == midi_note) begin 
                            voice_note_off[i] <= 1'b1;
                        end 
                    end 
                end 
            end

        end 
    end : drive_notes

endmodule 

`default_nettype wire