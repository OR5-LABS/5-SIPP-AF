// af2_fpu_pkg.sv - operation codes of the 5-SIPP-AF v2 FPU
package af2_fpu_pkg;
  typedef enum logic [4:0] {
    F_ADD, F_SUB, F_MUL,
    F_MADD, F_MSUB, F_NMSUB, F_NMADD,        // a*b+c, a*b-c, -(a*b)+c, -(a*b)-c
    F_DIV, F_SQRT,
    F_MIN, F_MAX, F_EQ, F_LT, F_LE, F_CLASS,
    F_SGNJ, F_SGNJN, F_SGNJX,
    F_TO_W, F_TO_WU, F_TO_L, F_TO_LU,        // a in format fmt -> integer
    F_FROM_W, F_FROM_WU, F_FROM_L, F_FROM_LU,// integer a -> format fmt
    F_CVT_FF,                                // a in the other format -> format fmt
    F_MV_X,                                  // FMV.X.W / FMV.X.D: bits of a (W sign-extended)
    F_MV_F                                   // FMV.W.X / FMV.D.X: bits of a (W NaN-boxed)
  } fop_e;
endpackage
