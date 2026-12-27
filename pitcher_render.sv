module vga_render_pitch (
	input  logic               pclk,
	input  logic               reset,
	input  logic               valid,
	input  logic        [9:0]  h_cnt,
	input  logic        [9:0]  v_cnt,
	input  logic        [2:0]  UI_state,
	input  logic        [1:0]  pitch_type,
	input  logic        [4:0]  aim_x,
	input  logic        [4:0]  aim_y,
	input  logic        [3:0]  circle_val,
	input  logic        [2:0]  accuracy_val,
	input  logic               ball_active,
	input  logic signed [10:0] ball_x,
	input  logic signed [10:0] ball_y,
	input  logic        [5:0]  ball_r,
	input  logic        [1:0]  balls,
	input  logic        [1:0]  strikes,
	input  logic        [1:0]  outs,
	input  logic        [2:0]  bases,
	input  logic        [3:0]  score,
	input  logic        [2:0]  result,
	output logic        [3:0]  vga_r,
	output logic        [3:0]  vga_g,
	output logic        [3:0]  vga_b
);

	localparam logic [2:0] STATE_TYPE   = 3'd0;
	localparam logic [2:0] STATE_AIM    = 3'd1;
	localparam logic [2:0] STATE_CIRCLE = 3'd2;
	localparam logic [2:0] STATE_WAIT   = 3'd4;
	localparam logic [2:0] STATE_SHOW   = 3'd6;
	localparam logic [9:0] SZ_X0 = 10'd256;
	localparam logic [9:0] SZ_Y0 = 10'd176;
	localparam logic [9:0] SZ_SIZE = 10'd128;

	logic [3:0] bg_r, bg_g, bg_b;
	logic in_sz, sz_border, in_aim, in_circle, in_ball;
	logic in_hud, in_type_panel, in_result_panel, in_pitch_card;
	logic selected_type_border;
	logic [9:0] aim_px, aim_py;
	logic signed [11:0] c_dx, c_dy, b_dx, b_dy;
	logic signed [23:0] c_dx_wide, c_dy_wide, b_dx_wide, b_dy_wide;
	logic [23:0] c_dist2, b_dist2;
	logic [7:0] circle_r, circle_r_in;
	logic [11:0] circle_r_wide, circle_r_in_wide, ball_r_wide;
	logic [23:0] circle_r_sq, circle_r_in_sq, ball_r_sq;
	logic [11:0] result_panel_x, result_panel_y;

	assign in_sz = (h_cnt >= SZ_X0) && (h_cnt < SZ_X0 + SZ_SIZE) &&
				   (v_cnt >= SZ_Y0) && (v_cnt < SZ_Y0 + SZ_SIZE);
	assign sz_border = in_sz &&
					   ((h_cnt < SZ_X0 + 2) ||
						(h_cnt >= SZ_X0 + SZ_SIZE - 2) ||
						(v_cnt < SZ_Y0 + 2) ||
						(v_cnt >= SZ_Y0 + SZ_SIZE - 2));

	assign aim_px = SZ_X0 + {3'd0, aim_x, 2'b00};
	assign aim_py = SZ_Y0 + {3'd0, aim_y, 2'b00};
	assign in_aim = ((UI_state == STATE_AIM) || (UI_state == STATE_CIRCLE)) &&
					(((h_cnt >= aim_px - 10'd5) && (h_cnt <= aim_px + 10'd5) &&
					  (v_cnt >= aim_py - 10'd1) && (v_cnt <= aim_py + 10'd1)) ||
					 ((v_cnt >= aim_py - 10'd5) && (v_cnt <= aim_py + 10'd5) &&
					  (h_cnt >= aim_px - 10'd1) && (h_cnt <= aim_px + 10'd1)));

	assign c_dx = $signed({2'b00, h_cnt}) - $signed({2'b00, aim_px});
	assign c_dy = $signed({2'b00, v_cnt}) - $signed({2'b00, aim_py});
	assign c_dx_wide = c_dx;
	assign c_dy_wide = c_dy;
	assign c_dist2 = c_dx_wide * c_dx_wide + c_dy_wide * c_dy_wide;
	assign circle_r = {3'd0, circle_val, 1'b0} + 8'd6;
	assign circle_r_in = (circle_r > 8'd2) ? circle_r - 8'd2 : 8'd0;
	assign circle_r_wide = {4'd0, circle_r};
	assign circle_r_in_wide = {4'd0, circle_r_in};
	assign circle_r_sq = circle_r_wide * circle_r_wide;
	assign circle_r_in_sq = circle_r_in_wide * circle_r_in_wide;
	assign in_circle = (UI_state == STATE_CIRCLE) &&
					   (c_dist2 <= circle_r_sq) &&
					   (c_dist2 >= circle_r_in_sq);

	assign b_dx = $signed({2'b00, h_cnt}) - $signed({{1{ball_x[10]}}, ball_x});
	assign b_dy = $signed({2'b00, v_cnt}) - $signed({{1{ball_y[10]}}, ball_y});
	assign b_dx_wide = b_dx;
	assign b_dy_wide = b_dy;
	assign b_dist2 = b_dx_wide * b_dx_wide + b_dy_wide * b_dy_wide;
	assign ball_r_wide = {6'd0, ball_r};
	assign ball_r_sq = ball_r_wide * ball_r_wide;
	assign in_ball = valid && ball_active &&
					 (b_dist2 <= ball_r_sq);

	always_comb begin
		// Stadium background: sky, wall, grass, then infield dirt.
		if (v_cnt < 10'd90) begin
			bg_r = 4'h0; bg_g = 4'h1; bg_b = 4'h3;
		end else if (v_cnt < 10'd180) begin
			bg_r = 4'h1; bg_g = 4'h3; bg_b = 4'h2;
		end else if (v_cnt < 10'd184) begin
			bg_r = 4'hC; bg_g = 4'hB; bg_b = 4'h4;
		end else if (v_cnt < 10'd330) begin
			if (v_cnt[5]) begin
				bg_r = 4'h2; bg_g = 4'h7; bg_b = 4'h2;
			end else begin
				bg_r = 4'h2; bg_g = 4'h6; bg_b = 4'h2;
			end
		end else begin
			bg_r = 4'h8; bg_g = 4'h5; bg_b = 4'h3;
		end

		in_hud = (v_cnt < 10'd42);
		in_type_panel = (v_cnt >= 10'd390) && (v_cnt < 10'd472) &&
						(h_cnt >= 10'd48) && (h_cnt < 10'd592);
		in_pitch_card = (v_cnt >= 10'd398) && (v_cnt < 10'd464) &&
						(((h_cnt >= 10'd64) && (h_cnt < 10'd184)) ||
						 ((h_cnt >= 10'd192) && (h_cnt < 10'd312)) ||
						 ((h_cnt >= 10'd320) && (h_cnt < 10'd440)) ||
						 ((h_cnt >= 10'd448) && (h_cnt < 10'd568)));
		selected_type_border = 1'b0;
		case (pitch_type)
			2'd0: selected_type_border = (h_cnt >= 10'd64) && (h_cnt < 10'd184) &&
					((h_cnt < 10'd68) || (h_cnt >= 10'd180) ||
					 (v_cnt < 10'd394) || (v_cnt >= 10'd468));
			2'd1: selected_type_border = (h_cnt >= 10'd192) && (h_cnt < 10'd312) &&
					((h_cnt < 10'd196) || (h_cnt >= 10'd308) ||
					 (v_cnt < 10'd394) || (v_cnt >= 10'd468));
			2'd2: selected_type_border = (h_cnt >= 10'd320) && (h_cnt < 10'd440) &&
					((h_cnt < 10'd324) || (h_cnt >= 10'd436) ||
					 (v_cnt < 10'd394) || (v_cnt >= 10'd468));
			default: selected_type_border = (h_cnt >= 10'd448) && (h_cnt < 10'd568) &&
					((h_cnt < 10'd452) || (h_cnt >= 10'd564) ||
					 (v_cnt < 10'd394) || (v_cnt >= 10'd468));
		endcase
		in_result_panel = (UI_state == STATE_SHOW) &&
						  (h_cnt >= 10'd220) && (h_cnt < 10'd420) &&
						  (v_cnt >= 10'd205) && (v_cnt < 10'd275);
		result_panel_x = h_cnt - 10'd220;
		result_panel_y = v_cnt - 10'd205;
	end

	always_comb begin
		if (!valid) begin
			vga_r = 4'h0; vga_g = 4'h0; vga_b = 4'h0;
		end else begin
			vga_r = bg_r; vga_g = bg_g; vga_b = bg_b;

			if (sz_border) begin
				vga_r = 4'hF; vga_g = 4'hF; vga_b = 4'hF;
			end
			if (in_circle) begin
				vga_r = 4'h0; vga_g = 4'hF; vga_b = 4'hF;
			end
			if (in_aim) begin
				vga_r = 4'hF; vga_g = 4'h2; vga_b = 4'h2;
			end
			if (in_ball) begin
				vga_r = 4'hF; vga_g = 4'hF; vga_b = 4'hF;
			end

			// Top scoreboard panel.
			if (in_hud) begin
				vga_r = 4'h0; vga_g = 4'h0; vga_b = 4'h1;
				if ((h_cnt >= 10'd16) && (h_cnt < 10'd16 + balls * 10'd18) &&
					(v_cnt >= 10'd12) && (v_cnt < 10'd28)) begin
					vga_r = 4'hF; vga_g = 4'hC; vga_b = 4'h2;
				end
				if ((h_cnt >= 10'd100) && (h_cnt < 10'd100 + strikes * 10'd18) &&
					(v_cnt >= 10'd12) && (v_cnt < 10'd28)) begin
					vga_r = 4'hF; vga_g = 4'hF; vga_b = 4'hF;
				end
				if ((h_cnt >= 10'd184) && (h_cnt < 10'd184 + outs * 10'd18) &&
					(v_cnt >= 10'd12) && (v_cnt < 10'd28)) begin
					vga_r = 4'hF; vga_g = 4'h2; vga_b = 4'h2;
				end
				if ((h_cnt >= 10'd320) && (h_cnt < 10'd332) &&
					(v_cnt >= 10'd10) && (v_cnt < 10'd32)) begin
					vga_r = bases[0] ? 4'hF : 4'h4;
					vga_g = bases[0] ? 4'hF : 4'h4;
					vga_b = bases[0] ? 4'hF : 4'h4;
				end
				if ((h_cnt >= 10'd336) && (h_cnt < 10'd348) &&
					(v_cnt >= 10'd10) && (v_cnt < 10'd32)) begin
					vga_r = bases[1] ? 4'hF : 4'h4;
					vga_g = bases[1] ? 4'hF : 4'h4;
					vga_b = bases[1] ? 4'hF : 4'h4;
				end
				if ((h_cnt >= 10'd352) && (h_cnt < 10'd364) &&
					(v_cnt >= 10'd10) && (v_cnt < 10'd32)) begin
					vga_r = bases[2] ? 4'hF : 4'h4;
					vga_g = bases[2] ? 4'hF : 4'h4;
					vga_b = bases[2] ? 4'hF : 4'h4;
				end
				if ((h_cnt >= 10'd560) && (h_cnt < 10'd560 + score * 10'd4) &&
					(v_cnt >= 10'd14) && (v_cnt < 10'd26)) begin
					vga_r = 4'h2; vga_g = 4'hF; vga_b = 4'h3;
				end
			end

			// Four pitch choices at the bottom; draw a bright border for the selection.
			if (in_type_panel && (UI_state == STATE_TYPE)) begin
				if (in_pitch_card) begin
					vga_r = pitch_type[0] ? 4'h2 : 4'h1;
					vga_g = pitch_type[0] ? 4'h4 : 4'h3;
					vga_b = pitch_type[0] ? 4'h8 : 4'h5;
				end
				if (selected_type_border) begin
					vga_r = 4'hF; vga_g = 4'hF; vga_b = 4'hF;
				end
			end

			// In the result screen, show a colored result card and accuracy bar.
			if (in_result_panel) begin
				case (result)
					3'd0: begin vga_r = 4'h2; vga_g = 4'h6; vga_b = 4'hF; end
					3'd1, 3'd2: begin vga_r = 4'hF; vga_g = 4'h3; vga_b = 4'h2; end
					default: begin vga_r = 4'h2; vga_g = 4'hC; vga_b = 4'h4; end
				endcase
				if ((result_panel_y >= 10'd48) && (result_panel_y < 10'd58) &&
					(result_panel_x < (10'd8 - {7'd0, accuracy_val}) * 10'd20)) begin
					vga_r = 4'hF; vga_g = 4'hF; vga_b = 4'hF;
				end
			end
		end
	end

endmodule
