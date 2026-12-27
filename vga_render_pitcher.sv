module renderer (
    input  logic               clk_25m,
    input  logic               video_on,
    input  logic [9:0]         px,
    input  logic [9:0]         py,
    input  logic [4:0]         aim_x,
    input  logic [4:0]         aim_y,
    input  logic signed [10:0] ball_x,
    input  logic signed [10:0] ball_y,
    input  logic [5:0]         ball_r,
    input  logic               pitch_active,

    output logic [3:0]         vga_r,
    output logic [3:0]         vga_g,
    output logic [3:0]         vga_b
);
    localparam signed [10:0] ZONE_CX = 11'sd367;
    localparam signed [10:0] ZONE_CY = 11'sd250;

    // 1. BRAM 背景讀取（320x240 -> 640x480 放大 2 倍）
    logic [18:0] background_addr;
    logic [3:0]  background_index;
    logic [11:0] bg_rgb;

    assign background_addr = (py * 17'd640) + px;

    blk_mem_pitch_ui pitcher_background (
        .clka  (clk_25m),
        .wea   (1'b0),
        .addra (background_addr),
        .dina  (4'd0),
        .douta (background_index)
    );

    // 4-bit 調色盤轉換（請依你產生 .coe 時的實際色表替換數值）
    always_comb begin
        case (background_index)
            4'd0:    bg_rgb = 12'hEDD; // 黑
            4'd1:    bg_rgb = 12'h8A4; // 白
            4'd2:    bg_rgb = 12'h693; // 深草綠
            4'd3:    bg_rgb = 12'hB74; // 亮草綠
            4'd4:    bg_rgb = 12'h864; // 紅土/內野
            4'd5:    bg_rgb = 12'h753; // 淺土色
            4'd6:    bg_rgb = 12'h253; // 天空藍
            4'd7:    bg_rgb = 12'h244; // 淺藍
            4'd8:    bg_rgb = 12'h243; // 灰
            4'd9:    bg_rgb = 12'h242; // 深灰
            4'd10:   bg_rgb = 12'h143; // 紅
            4'd11:   bg_rgb = 12'h322; // 黃
            4'd12:   bg_rgb = 12'h123; // 深棕
            4'd13:   bg_rgb = 12'h112; // 深藍
            4'd14:   bg_rgb = 12'h101; // 淺灰
            4'd15:   bg_rgb = 12'h120; // 膚色/橘
            default: bg_rgb = 12'hEDD;
        endcase
    end

    // 2. 前景物件判斷（統一轉成有號數比較）
    logic signed [10:0] px_s, py_s;
    assign px_s = $signed({1'b0, px});
    assign py_s = $signed({1'b0, py});

    logic signed [10:0] aim_px, aim_py;
    assign aim_px = ZONE_CX + (($signed({1'b0, aim_x}) - 11'sd16) <<< 1);
    assign aim_py = ZONE_CY + (($signed({1'b0, aim_y}) - 11'sd16) <<< 1);

    logic signed [11:0] dx, dy;
    logic [23:0]        dist_sq, r_sq;
    logic               in_ball;
    assign dx      = px_s - ball_x;
    assign dy      = py_s - ball_y;
    assign dist_sq = dx * dx + dy * dy;
    assign r_sq    = ball_r * ball_r;
    assign in_ball = pitch_active && (dist_sq <= r_sq);

    logic in_aim;
    assign in_aim = ((py_s == aim_py) && (px_s >= aim_px - 11'sd3) && (px_s <= aim_px + 11'sd3)) ||
                    ((px_s == aim_px) && (py_s >= aim_py - 11'sd3) && (py_s <= aim_py + 11'sd3));

    logic in_zone;
    assign in_zone = (
        (((px >= 10'd338 && px <= 10'd339) || (px >= 10'd395 && px <= 10'd396)) && (py >= 10'd220 && py <= 10'd280)) ||
        (((py >= 10'd220 && py <= 10'd221) || (py >= 10'd279 && py <= 10'd280)) && (px >= 10'd338 && px <= 10'd396))
    );

    // 3. 將 video_on 與前景旗標延遲 1 拍，與 BRAM 的輸出同步
    logic video_on_d, in_ball_d, in_aim_d, in_zone_d;
    always_ff @(posedge clk_25m) begin
        video_on_d <= video_on;
        in_ball_d  <= in_ball;
        in_aim_d   <= in_aim;
        in_zone_d  <= in_zone;
    end

    // 4. 圖層疊加輸出
    always_comb begin
        if (!video_on_d) begin
            {vga_r, vga_g, vga_b} = 12'h000;
        end else if (in_ball_d) begin
            {vga_r, vga_g, vga_b} = 12'hFFF; // 白色棒球
        end else if (in_aim_d) begin
            {vga_r, vga_g, vga_b} = 12'hF00; // 紅色準心
        end else if (in_zone_d) begin
            {vga_r, vga_g, vga_b} = 12'hFFF; // 白色好球帶框（若背景圖已自帶可刪掉）
        end else begin
            {vga_r, vga_g, vga_b} = bg_rgb;  // BRAM 背景圖
        end
    end
    
endmodule