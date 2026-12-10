
`default_nettype none

module parameter_manager (
    input  wire clk,
    input  wire rst,

    // Parameter write interface
    input  wire        param_write,
    input  wire [7:0]  param_addr,
    input  wire [15:0] param_data,

    // Amplitude ADSR
    output logic [6:0] k1_knob_val,
    output logic [6:0] k2_knob_val,
    output logic [6:0] k3_knob_val,
    output logic [6:0] k4_knob_val,
    output logic [6:0] k5_knob_val,
    output logic [6:0] k6_knob_val,
    output logic [6:0] k7_knob_val,
    output logic [6:0] k8_knob_val
);

    // Parameter addresses
    localparam logic [7:0]
        KNOB_K1_ADDR        = 8'd00,
        KNOB_K2_ADDR        = 8'd01,
        KNOB_K3_ADDR        = 8'd02,
        KNOB_K4_ADDR        = 8'd03,
        KNOB_K5_ADDR        = 8'd04,
        KNOB_K6_ADDR        = 8'd05,
        KNOB_K7_ADDR        = 8'd06,
        KNOB_K8_ADDR        = 8'd07;

    always_ff @(posedge clk) begin
        if (rst) begin

            k1_knob_val <= '0;
            k2_knob_val <= '0;
            k3_knob_val <= '0;
            k4_knob_val <= '0;
            k5_knob_val <= '0;
            k6_knob_val <= '0;
            k7_knob_val <= '0;
            k8_knob_val <= '0;

        end else if (param_write) begin

            case (param_addr)

                KNOB_K1_ADDR : k1_knob_val <= param_data[6:0];
                KNOB_K2_ADDR : k2_knob_val <= param_data[6:0];
                KNOB_K3_ADDR : k3_knob_val <= param_data[6:0];
                KNOB_K4_ADDR : k4_knob_val <= param_data[6:0];
                KNOB_K5_ADDR : k5_knob_val <= param_data[6:0];
                KNOB_K6_ADDR : k6_knob_val <= param_data[6:0];
                KNOB_K7_ADDR : k7_knob_val <= param_data[6:0];
                KNOB_K8_ADDR : k8_knob_val <= param_data[6:0];

                default: ;

            endcase
        end
    end

endmodule

`default_nettype wire
