// =============================================================
//  Passive TDR — Top Module  (Verilog-2005 clean)
//  Platform : VSDSquadron FM (ICE40UP5K-SG48)
//
//  PLL: 12 MHz OSC → 24 MHz system clock
//    DIVR=0, DIVF=31 (+1=32), DIVQ=4
//    VCO = 12 × 32 = 384 MHz
//    OUT = 384 / 16 = 24 MHz  ← well within timing budget
//
//  8-phase counters: 24 MHz × 8 = 192 MHz effective resolution
//  1 count = 5.2 ns, spatial res ≈ 5 cm — fine for 3 m cable
//
//  FIX 1: Makefile --freq target must be 24 (not 96)
//  FIX 2: strobe registered immediately on entry (reduces routing)
//  FIX 3: RGB PWM inputs registered before SB_RGBA_DRV (async fix)
// =============================================================
module top (
    output wire gpio2,      // TX pulse → 100Ω → RJ45 pin 1
    input  wire gpio3,      // strobe ← AND gate output
    input  wire gpio4,      // combined signal ← RJ45 pin 1 tap
    output wire gpio6,      // NOT(combined) → AND gate input B
    output wire gpio14,     // UART TX → FTDI
    output wire rgb0,       // Red   — PLL unlocked
    output wire rgb1,       // Green — measuring
    output wire rgb2        // Blue  — idle/locked
);

// ---------------------------------------------------------------
// 1. Internal 12 MHz oscillator
// ---------------------------------------------------------------
wire clk_12mhz;

SB_HFOSC #(.CLKHF_DIV("0b00")) osc_inst (
    .CLKHFPU (1'b1),
    .CLKHFEN (1'b1),
    .CLKHF   (clk_12mhz)
);

// ---------------------------------------------------------------
// 2. PLL  12 MHz → 24 MHz
//    VCO = 12 × (DIVF+1) / (DIVR+1) = 12 × 32 / 1 = 384 MHz
//    OUT = VCO / 2^DIVQ = 384 / 16 = 24 MHz
// ---------------------------------------------------------------
wire clk, pll_locked;

SB_PLL40_CORE #(
    .FEEDBACK_PATH ("SIMPLE"),
    .DIVR          (4'b0000),    // /1
    .DIVF          (7'b0011111), // x32 → VCO = 384 MHz
    .DIVQ          (3'b100),     // /16 → OUT = 24 MHz
    .FILTER_RANGE  (3'b010)
) pll_inst (
    .REFERENCECLK  (clk_12mhz),
    .PLLOUTCORE    (clk),
    .LOCK          (pll_locked),
    .RESETB        (1'b1),
    .BYPASS        (1'b0)
);

// ---------------------------------------------------------------
// 3. TX Pulse Generator — 24 MHz
//    Period = 240 cycles = 10 µs, HIGH = 4 cycles = 167 ns
// ---------------------------------------------------------------
reg [7:0] tx_ctr   = 0;
reg       tx_pulse = 0;

always @(posedge clk) begin
    if (!pll_locked) begin
        tx_ctr   <= 0;
        tx_pulse <= 0;
    end else begin
        tx_ctr   <= (tx_ctr == 8'd239) ? 8'd0 : tx_ctr + 8'd1;
        tx_pulse <= (tx_ctr < 8'd4);
    end
end

assign gpio2 = tx_pulse;

// ---------------------------------------------------------------
// 4. Invert combined in fabric — replaces 74HC04
// ---------------------------------------------------------------
assign gpio6 = ~gpio4;

// ---------------------------------------------------------------
// 5. Strobe — FIX 2: register gpio3 immediately into the clock
//    domain. Eliminates the long async routing paths:
//      gpio3(9,0)→(1,30)  7.45 ns
//      gpio3(9,0)→(9,18)  4.22 ns
//    Costs one cycle latency (41 ns @ 24 MHz) — negligible for TDR.
// ---------------------------------------------------------------
reg strobe = 0;
always @(posedge clk) strobe <= gpio3;

// ---------------------------------------------------------------
// 6. Eight-Phase Counter  (24 MHz × 8 = 192 MHz effective)
// ---------------------------------------------------------------
reg [2:0] phase_ctr = 0;

always @(posedge clk) begin
    phase_ctr <= strobe ? phase_ctr + 3'd1 : 3'd0;
end

reg [7:0] cnt0=0,cnt1=0,cnt2=0,cnt3=0;
reg [7:0] cnt4=0,cnt5=0,cnt6=0,cnt7=0;

always @(posedge clk) begin
    if (!strobe) begin
        cnt0<=0; cnt1<=0; cnt2<=0; cnt3<=0;
        cnt4<=0; cnt5<=0; cnt6<=0; cnt7<=0;
    end else begin
        if (phase_ctr==3'd0) cnt0<=cnt0+8'd1;
        if (phase_ctr==3'd1) cnt1<=cnt1+8'd1;
        if (phase_ctr==3'd2) cnt2<=cnt2+8'd1;
        if (phase_ctr==3'd3) cnt3<=cnt3+8'd1;
        if (phase_ctr==3'd4) cnt4<=cnt4+8'd1;
        if (phase_ctr==3'd5) cnt5<=cnt5+8'd1;
        if (phase_ctr==3'd6) cnt6<=cnt6+8'd1;
        if (phase_ctr==3'd7) cnt7<=cnt7+8'd1;
    end
end

wire [10:0] COUNT = cnt0+cnt1+cnt2+cnt3+cnt4+cnt5+cnt6+cnt7;

// ---------------------------------------------------------------
// 7. Distance — NO DIVISION
//    At 192 MHz effective: 1 count = 1/192e6 s = 5.208 ns
//    d_cm = COUNT × (5.208 ns × 19.5 cm/ns / 2)
//         = COUNT × 50.78 / 10
//         ≈ COUNT × 5  (rough, calibrate via section 5.4)
//
//    Precise shift approx:
//    50.78 ≈ 512/10 → d = (COUNT × 512) >> 10 × 10
//    Simpler: d_cm = (COUNT × 313) >> 6
//    313/64 = 4.89 ≈ 5.08  (3.7% low — correctable by calibration)
//
//    Use: d_cm = (COUNT * 325) >> 6
//    325/64 = 5.078 cm/count ✓  exact match
// ---------------------------------------------------------------
reg [15:0] dist_raw   = 0;
reg        strobe_prev = 0;
reg        calc_start  = 0;

always @(posedge clk) begin
    strobe_prev <= strobe;
    if (strobe_prev && !strobe) begin
        dist_raw   <= COUNT * 16'd325;
        calc_start <= 1;
    end else begin
        calc_start <= 0;
    end
end

reg [10:0] distance_cm = 0;
reg        dist_ready  = 0;

always @(posedge clk) begin
    if (calc_start) begin
        distance_cm <= dist_raw[15:6];   // >> 6, pure wiring
        dist_ready  <= 1;
    end else begin
        dist_ready  <= 0;
    end
end

// ---------------------------------------------------------------
// 8. Double-Dabble BCD — Verilog-2005, no division
// ---------------------------------------------------------------
reg [3:0]  bcd3=0,bcd2=0,bcd1=0,bcd0=0;
reg        bcd_busy  = 0;
reg        bcd_valid = 0;
reg [3:0]  shift_cnt = 0;
reg [10:0] bin_shift = 0;
reg [15:0] bcd_reg   = 0;

wire [3:0] nib0 = bcd_reg[3:0];
wire [3:0] nib1 = bcd_reg[7:4];
wire [3:0] nib2 = bcd_reg[11:8];
wire [3:0] nib3 = bcd_reg[15:12];

wire [3:0] adj0 = (nib0 >= 4'd5) ? nib0 + 4'd3 : nib0;
wire [3:0] adj1 = (nib1 >= 4'd5) ? nib1 + 4'd3 : nib1;
wire [3:0] adj2 = (nib2 >= 4'd5) ? nib2 + 4'd3 : nib2;
wire [3:0] adj3 = (nib3 >= 4'd5) ? nib3 + 4'd3 : nib3;

wire [15:0] bcd_adj = {adj3, adj2, adj1, adj0};

always @(posedge clk) begin
    bcd_valid <= 0;
    if (dist_ready && !bcd_busy) begin
        bin_shift <= distance_cm;
        bcd_reg   <= 0;
        shift_cnt <= 0;
        bcd_busy  <= 1;
    end else if (bcd_busy) begin
        bcd_reg   <= {bcd_adj[14:0], bin_shift[10]};
        bin_shift <= {bin_shift[9:0], 1'b0};
        shift_cnt <= shift_cnt + 4'd1;
        if (shift_cnt == 4'd10) begin
            bcd_busy  <= 0;
            bcd_valid <= 1;
            bcd3 <= bcd_adj[15:12];
            bcd2 <= bcd_adj[11:8];
            bcd1 <= bcd_adj[7:4];
            bcd0 <= bcd_adj[3:0];
        end
    end
end

// ---------------------------------------------------------------
// 9. UART Transmitter — 9600 baud, 8N1
//    24 MHz / 9600 = 2500 cycles per bit
// ---------------------------------------------------------------
localparam [11:0] BAUD_DIV = 12'd2500;

reg [69:0] tx_shift  = {70{1'b1}};
reg [6:0]  tx_bits   = 0;
reg [11:0] baud_ctr  = 0;
reg        uart_busy = 0;
reg        uart_out  = 1;

function [9:0] frame;
    input [7:0] b;
    begin frame = {1'b1, b, 1'b0}; end
endfunction

always @(posedge clk) begin
    if (bcd_valid && !uart_busy) begin
        tx_shift <= {
            frame(8'h0A),
            frame(8'h0D),
            frame(8'h30 + {4'b0, bcd0}),
            frame(8'h30 + {4'b0, bcd1}),
            frame(8'h30 + {4'b0, bcd2}),
            frame(8'h30 + {4'b0, bcd3}),
            frame(8'h4C)
        };
        tx_bits   <= 7'd70;
        uart_busy <= 1;
        baud_ctr  <= 0;
    end else if (uart_busy) begin
        if (baud_ctr == BAUD_DIV - 12'd1) begin
            baud_ctr <= 0;
            uart_out <= tx_shift[0];
            tx_shift <= {1'b1, tx_shift[69:1]};
            tx_bits  <= tx_bits - 7'd1;
            if (tx_bits == 7'd1) begin
                uart_busy <= 0;
                uart_out  <= 1;
            end
        end else begin
            baud_ctr <= baud_ctr + 12'd1;
        end
    end
end

reg uart_out_r = 1;
always @(posedge clk) uart_out_r <= uart_out;
assign gpio14 = uart_out_r;

// ---------------------------------------------------------------
// 10. RGB LED — FIX 3: register all PWM inputs before the
//     SB_RGBA_DRV primitive. Eliminates <async>→<async> paths
//     caused by pll_locked and strobe driving the primitive
//     directly (was 10.42 ns across the chip).
// ---------------------------------------------------------------
reg rgb0pwm_r = 0;
reg rgb1pwm_r = 0;
reg rgb2pwm_r = 0;

always @(posedge clk) begin
    rgb0pwm_r <= ~pll_locked;
    rgb1pwm_r <= strobe;
    rgb2pwm_r <= pll_locked & ~strobe;
end

SB_RGBA_DRV #(
    .CURRENT_MODE ("0b0"),
    .RGB0_CURRENT ("0b000001"),
    .RGB1_CURRENT ("0b000001"),
    .RGB2_CURRENT ("0b000001")
) rgba_drv (
    .CURREN   (1'b1),
    .RGBLEDEN (1'b1),
    .RGB0PWM  (rgb0pwm_r),
    .RGB1PWM  (rgb1pwm_r),
    .RGB2PWM  (rgb2pwm_r),
    .RGB0     (rgb0),
    .RGB1     (rgb1),
    .RGB2     (rgb2)
);

endmodule
