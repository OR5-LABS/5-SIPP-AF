// ============================================================================
// af2_fpu.sv - F and D floating-point unit of 5-SIPP-AF v2
//
// One shared multi-cycle datapath for add, mul, fma, conversions and the rounding of
// div and sqrt, both formats. Single-precision operands are widened exactly on entry;
// the only format-dependent steps are the rounding position and the exponent range.
// Subnormal operands and results, the five rounding modes and all flags follow IEEE 754
// with the RISC-V choices (canonical NaN, tininess after rounding).
//
//   start -> result valid (`done`), cycles:
//     min/max/cmp/class/sgnj/moves, special values   1
//     conversions                                     3
//     add, sub, mul                                   5
//     fma                                             6
//     div, sqrt                                      17 (S), 31 (D)
//     + 2 when a multiplicand, dividend, divisor or radicand is subnormal
//     + 1 when the result is below the normal range
//
// Handshake: `start` is accepted when `busy` is 0 (also in the cycle of `done`). `done` is
// high for one cycle with `result` and `flags`. `kill` drops the operation in progress and
// a `start` in the same cycle. rm must be resolved by the core (0..4).
// ============================================================================
`default_nettype none
module af2_fpu
  import af2_fpu_pkg::*;
(
  input  wire logic        clk, rst,
  input  wire logic        start, kill,
  input  wire fop_e        op,
  input  wire logic        fmt,          // 0 = S, 1 = D; destination format for F_CVT_FF
  input  wire logic [2:0]  rm,
  input  wire logic [63:0] a, b, c,
  output logic             busy, done,
  output logic [63:0]      result,
  output logic [4:0]       flags         // NV DZ OF UF NX
);
  localparam int FW = 161;               // frame: 53-bit addend above a 106-bit product + 2
  typedef logic signed [12:0] exp_t;

  // ---- operand unpacking -------------------------------------------------------
  typedef struct packed {
    logic sgn; exp_t e; logic [52:0] m;  // value = m * 2^(e-52); m is not normalised for subnormals
    logic zero, inf, nan, snan, sub;
  } num_t;
  function automatic num_t unpack(input logic [63:0] x, input logic d);
    logic [31:0] s; logic ez, eo, mz;
    s = (&x[63:32]) ? x[31:0] : 32'h7fc0_0000;       // not NaN-boxed: canonical NaN
    unpack.sgn = d ? x[63] : s[31];
    ez = d ? (x[62:52] == 0) : (s[30:23] == 0);
    eo = d ? (&x[62:52])     : (&s[30:23]);
    mz = d ? (x[51:0] == 0)  : (s[22:0] == 0);
    unpack.e = d ? (exp_t'({2'b0, x[62:53], x[52] | ez}) - 13'sd1023)
                 : (exp_t'({5'b0, s[30:24], s[23] | ez}) - 13'sd127);
    unpack.m    = {!ez, d ? x[51:0] : {s[22:0], 29'b0}};
    unpack.zero = ez && mz;  unpack.sub  = ez && !mz;
    unpack.inf  = eo && mz;  unpack.nan  = eo && !mz;
    unpack.snan = eo && !mz && !(d ? x[51] : s[22]);
  endfunction

  wire is_ff   = (op == F_CVT_FF);
  num_t ua, ub, uc;
  assign ua = unpack(a, fmt ^ is_ff);
  assign ub = unpack(b, fmt);
  assign uc = unpack(c, fmt);

  // operation classes
  wire is_add  = (op == F_ADD) || (op == F_SUB);
  wire is_mul  = (op == F_MUL);
  wire is_fma  = (op == F_MADD) || (op == F_MSUB) || (op == F_NMSUB) || (op == F_NMADD);
  wire is_div  = (op == F_DIV);
  wire is_sqrt = (op == F_SQRT);
  wire is_f2i  = (op == F_TO_W) || (op == F_TO_WU) || (op == F_TO_L) || (op == F_TO_LU);
  wire is_i2f  = (op == F_FROM_W) || (op == F_FROM_WU) || (op == F_FROM_L) || (op == F_FROM_LU);

  // the addend and the effective signs of product (or first operand) and addend
  num_t ud;  assign ud = is_add ? ub : uc;
  wire sp0 = (is_mul || is_div) ? (ua.sgn ^ ub.sgn)
           : is_fma ? (ua.sgn ^ ub.sgn ^ ((op == F_NMSUB) || (op == F_NMADD))) : ua.sgn;
  wire sd0 = ud.sgn ^ ((op == F_SUB) || (op == F_MSUB) || (op == F_NMADD));

  // ---- constants ----------------------------------------------------------------
  function automatic logic [63:0] f_nan(input logic d); f_nan = d ? 64'h7ff8_0000_0000_0000 : 64'hffff_ffff_7fc0_0000; endfunction
  function automatic logic [63:0] f_inf(input logic d, s); f_inf = d ? {s, 63'h7ff0_0000_0000_0000} : {32'hffff_ffff, s, 31'h7f80_0000}; endfunction
  function automatic logic [63:0] f_zero(input logic d, s); f_zero = d ? {s, 63'b0} : {32'hffff_ffff, s, 31'b0}; endfunction
  function automatic logic [63:0] f_max(input logic d, s); f_max = d ? {s, 63'h7fef_ffff_ffff_ffff} : {32'hffff_ffff, s, 31'h7f7f_ffff}; endfunction

  // ---- results known at the start -------------------------------------------------
  wire [31:0] as = (&a[63:32]) ? a[31:0] : 32'h7fc0_0000;
  wire [31:0] bs = (&b[63:32]) ? b[31:0] : 32'h7fc0_0000;
  wire [63:0] ca = fmt ? a : {{32{as[31]}}, as};      // order-preserving view for comparisons
  wire [63:0] cb = fmt ? b : {{32{bs[31]}}, bs};
  wire        eq_bits = (ca == cb), lt_u = (ca[62:0] < cb[62:0]);
  wire        both0   = ua.zero && ub.zero;
  wire        a_lt_b  = (ca[63] != cb[63]) ? ca[63] : (ca[63] ? (!lt_u && !eq_bits) : lt_u);
  wire        any_nan = ua.nan | ub.nan, any_snan = ua.snan | ub.snan;
  wire        pinf    = ua.inf | ub.inf;              // product (or quotient operand) infinite
  wire        inf_x0  = (ua.inf && ub.zero) || (ua.zero && ub.inf);
  wire        sgnj_s  = (op == F_SGNJN) ? !(fmt ? b[63] : bs[31]) :
                        (op == F_SGNJX) ? ((fmt ? b[63] : bs[31]) ^ (fmt ? a[63] : as[31])) : (fmt ? b[63] : bs[31]);
  logic        sp_v;                                   // special: finished without the datapath
  logic [63:0] sp_r;  logic [4:0] sp_f;
  always_comb begin
    sp_v = 1'b1; sp_r = f_nan(fmt); sp_f = 5'b0;
    unique case (op)
      F_ADD, F_SUB: begin
        if (any_nan) sp_f[4] = any_snan;
        else if (ua.inf && ub.inf && (sp0 != sd0)) sp_f[4] = 1'b1;
        else if (ua.inf) sp_r = f_inf(fmt, sp0);
        else if (ub.inf) sp_r = f_inf(fmt, sd0);
        else sp_v = 1'b0;
      end
      F_MUL: begin
        if (any_nan) sp_f[4] = any_snan;
        else if (inf_x0) sp_f[4] = 1'b1;
        else if (pinf) sp_r = f_inf(fmt, sp0);
        else if (ua.zero || ub.zero) sp_r = f_zero(fmt, sp0);
        else sp_v = 1'b0;
      end
      F_MADD, F_MSUB, F_NMSUB, F_NMADD: begin
        if (any_nan || uc.nan || inf_x0) sp_f[4] = any_snan | uc.snan | inf_x0;   // inf*0 is invalid even with a quiet NaN addend
        else if (pinf && uc.inf && (sp0 != sd0)) sp_f[4] = 1'b1;
        else if (pinf) sp_r = f_inf(fmt, sp0);
        else if (uc.inf) sp_r = f_inf(fmt, sd0);
        else sp_v = 1'b0;
      end
      F_DIV: begin
        if (any_nan) sp_f[4] = any_snan;
        else if ((ua.inf && ub.inf) || both0) sp_f[4] = 1'b1;
        else if (ua.inf) sp_r = f_inf(fmt, sp0);
        else if (ub.inf || ua.zero) sp_r = f_zero(fmt, sp0);
        else if (ub.zero) begin sp_r = f_inf(fmt, sp0); sp_f[3] = 1'b1; end
        else sp_v = 1'b0;
      end
      F_SQRT: begin
        if (ua.nan) sp_f[4] = ua.snan;
        else if (ua.zero) sp_r = f_zero(fmt, ua.sgn);
        else if (ua.sgn) sp_f[4] = 1'b1;
        else if (ua.inf) sp_r = f_inf(fmt, 1'b0);
        else sp_v = 1'b0;
      end
      F_MIN, F_MAX: begin
        sp_f[4] = any_snan;
        if (ua.nan && ub.nan) ;                        // canonical NaN
        else if (ua.nan) sp_r = b;
        else if (ub.nan) sp_r = a;
        else sp_r = (a_lt_b ^ (op == F_MAX)) ? a : b;  // -0 orders below +0
      end
      F_EQ: begin sp_r = {63'b0, !any_nan && (eq_bits || both0)}; sp_f[4] = any_snan; end
      F_LT: begin sp_r = {63'b0, !any_nan && a_lt_b && !both0}; sp_f[4] = any_nan; end
      F_LE: begin sp_r = {63'b0, !any_nan && (a_lt_b || eq_bits || both0)}; sp_f[4] = any_nan; end
      F_CLASS: sp_r = {54'b0, ua.nan && !ua.snan, ua.snan,
                       !ua.sgn && ua.inf, !ua.sgn && !ua.inf && !ua.nan && !ua.zero && !ua.sub,
                       !ua.sgn && ua.sub, !ua.sgn && ua.zero, ua.sgn && ua.zero, ua.sgn && ua.sub,
                       ua.sgn && !ua.inf && !ua.nan && !ua.zero && !ua.sub, ua.sgn && ua.inf};
      F_SGNJ, F_SGNJN, F_SGNJX: sp_r = fmt ? {sgnj_s, a[62:0]} : {32'hffff_ffff, sgnj_s, as[30:0]};
      F_CVT_FF: begin
        if (ua.nan) sp_f[4] = ua.snan;
        else if (ua.inf) sp_r = f_inf(fmt, ua.sgn);
        else if (ua.zero) sp_r = f_zero(fmt, ua.sgn);
        else sp_v = 1'b0;
      end
      F_MV_X: sp_r = fmt ? a : {{32{a[31]}}, a[31:0]};
      F_MV_F: sp_r = fmt ? a : {32'hffff_ffff, a[31:0]};
      default: sp_v = 1'b0;
    endcase
  end

  // integer operand of int -> float
  wire        i_word = (op == F_FROM_W) || (op == F_FROM_WU);
  wire        i_sgn  = (op == F_FROM_W) ? a[31] : (op == F_FROM_L) && a[63];
  wire [63:0] i_ext  = i_word ? {{32{i_sgn}}, a[31:0]} : a;
  wire [63:0] i_mag  = i_sgn ? (~i_ext + 64'd1) : i_ext;

  // ---- state -------------------------------------------------------------------
  typedef enum logic [3:0] { IDLE, PREA, PREB, MUL1, MUL2, ALIGN, ADD, ITER, NORM, DEN, ROUND, IALGN, IRND } st_e;
  st_e st;
  fop_e        op_q;  logic fmt_q;  logic [2:0] rm_q;
  logic        sp, sd, sr;                             // signs: product, addend, result
  logic        fma_q, div_q, mul_q, add_q;
  logic [52:0] ma, mb, md;
  exp_t        ea, eb, ed, ep, eref, er;
  logic        pz;                                     // product is zero
  logic        a_big, a_nan, a_sgn;                    // float -> int: inf/NaN class
  logic [105:0] P;                                     // product (or first addend)
  logic [FW-1:0] C, R, N;                              // aligned addend; datapath result; normalised
  logic        stC, stR, nz;
  logic        den, tiny;

  assign busy = (st != IDLE);

  // ---- multiplier: 53 x 53 from twelve registered partial products ----------------
  // (24-24-5 bits by 17-17-17-2 bits; the large ones map to DSP blocks)
  (* use_dsp = "yes" *) logic [40:0] pp [0:1][0:2];
  logic [28:0] ph [0:2];  logic [54:0] pt;
  always_ff @(posedge clk) begin
    for (int j = 0; j < 3; j++) begin
      pp[0][j] <= ma[23:0]  * mb[17*j +: 17];
      pp[1][j] <= ma[47:24] * mb[17*j +: 17];
      ph[j]    <= ma[52:48] * mb[17*j +: 17];
    end
    pt <= ma * mb[52:51];
  end
  // each row is ma * mb_j without overlap between its first and third part
  wire [69:0] row0 = {ph[0][21:0], 7'b0, pp[0][0]} + {5'b0, pp[1][0], 24'b0};
  wire [69:0] row1 = {ph[1][21:0], 7'b0, pp[0][1]} + {5'b0, pp[1][1], 24'b0};
  wire [69:0] row2 = {ph[2][21:0], 7'b0, pp[0][2]} + {5'b0, pp[1][2], 24'b0};
  wire [105:0] ps1 = {36'b0, row0} + {19'b0, row1, 17'b0};
  wire [105:0] ps2 = {2'b0, row2, 34'b0} + {pt, 51'b0};
  wire [105:0] prod = ps1 + ps2;

  // ---- right shifter: addend alignment, subnormal results, float -> int ------------
  wire exp_t  ep_w  = add_q ? ea : ep;
  wire exp_t  s_al  = ep_w - ed + 13'sd56;             // addend msb starts 56 bits above the product's unit bit
  wire        al_lo = pz || (s_al < 0);                // addend dominates: product only matters as sticky
  wire exp_t  s_i   = 13'sd63 - ea;
  wire exp_t  s_dn  = (fmt_q ? -13'sd1022 : -13'sd126) - er;
  wire exp_t  s_w   = (st == DEN) ? s_dn : (st == IALGN) ? s_i : (al_lo ? 13'sd0 : s_al);
  wire [7:0]  s_amt = (s_w > 13'sd163) ? 8'd163 : s_w[7:0];
  wire [54:0] s_src = (st == DEN) ? N[FW-1 -: 55] : (st == IALGN) ? {ma, 2'b0} : {md, 2'b0};
  wire [FW+54:0] s_out = {s_src, 161'b0} >> s_amt;     // frame, then the bits shifted out
  wire        s_st  = |s_out[54:0] | (s_amt == 8'd163 && |s_src);

  // ---- adder -------------------------------------------------------------------------
  wire          sub = sp ^ sd;
  wire [FW:0]   Pw  = {{(FW+1-106){1'b0}}, P};
  wire [FW:0]   Cw  = {sub, C ^ {FW{sub}}};
  wire [FW:0]   sA  = Pw + Cw + {{FW{1'b0}}, sub & !stC};   // P - C
  wire [FW:0]   sB  = Pw + Cw;                              // P - C - 1 = ~(C - P)
  wire          neg = sub & sA[FW];

  // ---- normaliser ---------------------------------------------------------------------
  logic [7:0] lz;  logic r_zero;
  af2_fpu_lzc #(.W(FW)) u_lzc (.x(R), .n(lz), .zero(r_zero));
  wire [FW-1:0] Rn   = R << lz;
  wire exp_t    er_n = eref + 13'sd56 - exp_t'({5'b0, lz});

  // ---- digit recurrence for div and sqrt: two result bits per cycle ---------------------
  logic [58:0] rem;  logic [55:0] q;  logic [53:0] rad;  logic [4:0] it;
  function automatic logic [59:0] step(input logic dv, input logic [58:0] r, input logic [55:0] qq,
                                       input logic [1:0] x2, input logic [52:0] d);
    logic [58:0] sh, tr;
    sh = dv ? {r[57:0], 1'b0} : {r[56:0], x2};
    tr = sh - (dv ? {5'b0, d, 1'b0} : {1'b0, qq, 2'b01});
    step = tr[58] ? {1'b0, sh} : {1'b1, tr};
  endfunction
  wire [59:0] t1 = step(div_q, rem, q, rad[53:52], mb);
  wire [55:0] q1 = {q[54:0], t1[59]};
  wire [59:0] t2 = step(div_q, t1[58:0], q1, rad[51:50], mb);

  // ---- rounding ---------------------------------------------------------------------------
  function automatic logic round_up(input logic [2:0] m, input logic s, lsb, g, t);
    unique case (m)
      3'd0:    round_up = g & (t | lsb);
      3'd1:    round_up = 1'b0;
      3'd2:    round_up = s & (g | t);
      3'd3:    round_up = !s & (g | t);
      default: round_up = g;
    endcase
  endfunction
  wire        r_g   = fmt_q ? N[107] : N[136];
  wire        r_t   = (|N[106:0]) | stR | (!fmt_q & (|N[135:107]));
  wire        r_lsb = fmt_q ? N[108] : N[137];
  wire        r_up  = round_up(rm_q, sr, r_lsb, r_g, r_t);
  wire [52:0] r_m   = fmt_q ? N[160:108] : {N[160:137], 29'b0};
  wire [53:0] r_sum = {1'b0, r_m} + (fmt_q ? {53'b0, r_up} : {24'b0, r_up, 29'b0});
  wire        r_nx  = r_g | r_t;
  wire exp_t  r_be  = er + (fmt_q ? 13'sd1023 : 13'sd127) + exp_t'({12'b0, r_sum[53]});
  wire        r_of  = !den && (r_be >= (fmt_q ? 13'sd2047 : 13'sd255));
  wire        r_inf = (rm_q == 3'd0) || (rm_q == 3'd4) || (rm_q == 3'd2 && sr) || (rm_q == 3'd3 && !sr);
  wire [10:0] r_exp = den ? {10'b0, r_sum[52]} : r_be[10:0];
  wire [63:0] r_pack = fmt_q ? {sr, r_exp, r_sum[51:0]} : {32'hffff_ffff, sr, r_exp[7:0], r_sum[51:29]};
  // tininess is judged after rounding with an unbounded exponent: just below the normal range,
  // a significand of all ones that rounds up is not tiny
  wire        d_ones = fmt_q ? (&N[160:108]) : (&N[160:137]);

  // float -> int
  wire        k_uns = (op_q == F_TO_WU) || (op_q == F_TO_LU), k_l = (op_q == F_TO_L) || (op_q == F_TO_LU);
  wire        k_nx  = C[96] | (|C[95:0]) | stC;
  wire        k_up  = round_up(rm_q, a_sgn, C[97], C[96], (|C[95:0]) | stC);
  wire [64:0] k_mag = {1'b0, C[160:97]} + {64'b0, k_up};
  wire        k_ov  = a_big || a_nan ||
                      (a_sgn ? (k_uns ? (k_mag != 0) : (k_l ? (k_mag > 65'h0_8000_0000_0000_0000) : (k_mag > 65'h0_0000_0000_8000_0000)))
                             : (k_l ? (k_mag[64] | (!k_uns & k_mag[63])) : ((|k_mag[64:32]) | (!k_uns & k_mag[31]))));
  wire [63:0] k_val = a_sgn ? (~k_mag[63:0] + 64'd1) : k_mag[63:0];
  wire        k_low = a_sgn && !a_nan;                 // saturate towards the minimum
  wire [63:0] k_sat = k_low ? (k_uns ? 64'd0 : (k_l ? 64'h8000_0000_0000_0000 : 64'hffff_ffff_8000_0000))
                            : (k_uns ? 64'hffff_ffff_ffff_ffff : (k_l ? 64'h7fff_ffff_ffff_ffff : 64'h0000_0000_7fff_ffff));

  always_ff @(posedge clk) begin
    done <= 1'b0;
    if (rst || kill) st <= IDLE;
    else unique case (st)
      IDLE: if (start) begin
        op_q <= op; fmt_q <= fmt; rm_q <= rm; den <= 1'b0; tiny <= 1'b0; stR <= 1'b0; stC <= 1'b0;
        ma <= ua.m; mb <= ub.m; md <= ud.m; ea <= ua.e; eb <= ub.e; ed <= ud.e;
        sp <= sp0; sd <= sd0; sr <= is_i2f ? i_sgn : (is_sqrt ? 1'b0 : sp0);
        pz <= ua.zero || (ub.zero && !is_add);
        fma_q <= is_fma; mul_q <= is_mul; add_q <= is_add; div_q <= is_div;
        a_sgn <= ua.sgn; a_nan <= ua.nan; a_big <= ua.inf || (ua.e > 13'sd63);
        P    <= {1'b0, ua.m, 52'b0};
        // R holds what the first use of the normaliser needs
        R    <= is_i2f ? {i_mag, 97'b0} : {ua.m, 108'b0};
        eref <= is_i2f ? 13'sd7 : (ua.e - 13'sd56);
        if (sp_v && !is_f2i && !is_i2f) begin
          result <= sp_r; flags <= sp_f; done <= 1'b1;
        end
        else if (is_i2f || is_ff) st <= NORM;
        else if (is_f2i)          st <= IALGN;
        else if (is_add)          st <= ALIGN;
        else if (ua.sub || (ub.sub && !is_sqrt)) st <= PREA;
        else st <= (is_div || is_sqrt) ? ITER : MUL1;
      end

      // normalise the operands of mul, fma, div, sqrt (only when one is subnormal)
      PREA: begin
        ma <= Rn[FW-1 -: 53]; ea <= er_n; R <= {mb, 108'b0}; eref <= eb - 13'sd56; st <= PREB;
      end
      PREB: begin
        mb <= Rn[FW-1 -: 53]; eb <= er_n; st <= (div_q || op_q == F_SQRT) ? ITER : MUL1;
      end

      MUL1: begin ep <= ea + eb; st <= MUL2; end
      MUL2: begin
        P <= prod; R <= {55'b0, prod}; eref <= ep;
        if (fma_q) begin
          C <= s_out[FW+54:55]; stC <= s_st; if (al_lo) eref <= ed - 13'sd56; st <= ADD;
        end else st <= NORM;
      end
      ALIGN: begin
        C <= s_out[FW+54:55]; stC <= s_st; eref <= al_lo ? (ed - 13'sd56) : ea; st <= ADD;
      end
      ADD: begin
        R   <= neg ? ~sB[FW-1:0] : sA[FW-1:0];
        stR <= stC;
        // exact zero: +0, or -0 when rounding down; equal signs keep theirs
        sr  <= (sub && !stC && (sA == 0)) ? (rm_q == 3'd2) : (neg ? sd : sp);
        st  <= NORM;
      end

      ITER: begin
        rem <= t2[58:0]; q <= {q1[54:0], t2[59]}; rad <= {rad[49:0], 4'b0}; it <= it - 5'd1;
        if (it == 5'd1) st <= NORM;
      end

      NORM: begin
        N <= Rn; er <= er_n; nz <= !r_zero;
        st <= ROUND;
        if (!r_zero && (er_n < (fmt_q ? -13'sd1022 : -13'sd126))) begin den <= 1'b1; st <= DEN; end
      end
      DEN: begin
        tiny <= !(s_dn == 13'sd1 && d_ones && r_up);
        N    <= {s_out[FW+54:55]};
        stR  <= stR | s_st | (|N[105:0]);
        st   <= ROUND;
      end
      ROUND: begin
        st <= IDLE; done <= 1'b1;
        if (!nz) begin result <= f_zero(fmt_q, sr); flags <= 5'b0; end
        else if (r_of) begin result <= r_inf ? f_inf(fmt_q, sr) : f_max(fmt_q, sr); flags <= 5'b00101; end
        else begin result <= r_pack; flags <= {3'b0, den & tiny & r_nx, r_nx}; end
      end

      IALGN: begin C <= s_out[FW+54:55]; stC <= s_st; st <= IRND; end
      IRND: begin
        st <= IDLE; done <= 1'b1;
        result <= k_ov ? k_sat : (k_l ? k_val : {{32{k_val[31]}}, k_val[31:0]});
        flags  <= k_ov ? 5'b10000 : {4'b0, k_nx};
      end
      default: st <= IDLE;
    endcase

    // div/sqrt set-up happens on the way into ITER; the last step loads the frame
    if (st != ITER) begin
      q   <= '0;
      it  <= (st == IDLE ? fmt : fmt_q) ? 5'd28 : 5'd14;
    end
    if (st == IDLE) begin
      rem <= is_div ? {6'b0, ua.m} : '0;
      rad <= ua.e[0] ? {ua.m, 1'b0} : {1'b0, ua.m};
    end else if (st == PREB) begin
      rem <= div_q ? {6'b0, ma} : '0;
      rad <= ea[0] ? {ma, 1'b0} : {1'b0, ma};
    end
    if (st == ITER && it == 5'd1) begin
      R    <= fmt_q ? {q1[54:0], t2[59], 105'b0} : {q1[26:0], t2[59], 133'b0};
      eref <= (div_q ? (ea - eb) : (ea >>> 1)) - 13'sd56;
      stR  <= (t2[58:0] != 0);
    end
  end
endmodule
`default_nettype wire
