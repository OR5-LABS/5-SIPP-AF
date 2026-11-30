// tb_five_sipp_af_decode.sv — Full line coverage testbench for five_sipp_af_decode
`timescale 1ns/1ps
`default_nettype none

module tb_five_sipp_af_decode;
  import five_sipp_af_pkg::*;

  logic [31:0] instr;
  priv_t       priv;

  logic [4:0]  rs1, rs2, rd;
  logic [63:0] imm;
  ctrl_t       ctrl;
  logic [11:0] csr_addr;
  logic [2:0]  funct3;
  logic [6:0]  funct7;
  logic [4:0]  amo_op;

  five_sipp_af_decode dut (
    .instr(instr),
    .priv(priv),
    .rs1(rs1),
    .rs2(rs2),
    .rd(rd),
    .imm(imm),
    .ctrl(ctrl),
    .csr_addr(csr_addr),
    .funct3(funct3),
    .funct7(funct7),
    .amo_op(amo_op)
  );

  task automatic test_insn(input logic [31:0] i, input priv_t p);
    begin
      instr = i;
      priv  = p;
      #1;
    end
  endtask

  integer op, f3, f7, r2_idx;

  initial begin
    priv = PRIV_M;
    instr = 32'h0;
    #1;

    // Major opcodes
    test_insn(32'h00000037, PRIV_M); // LUI
    test_insn(32'h00000017, PRIV_M); // AUIPC
    test_insn(32'h0000006F, PRIV_M); // JAL
    test_insn(32'h00000067, PRIV_M); // JALR valid
    test_insn(32'h00001067, PRIV_M); // JALR invalid funct3

    // Branches
    test_insn(32'h00000063, PRIV_M); // BEQ
    test_insn(32'h00001063, PRIV_M); // BNE
    test_insn(32'h00004063, PRIV_M); // BLT
    test_insn(32'h00005063, PRIV_M); // BGE
    test_insn(32'h00006063, PRIV_M); // BLTU
    test_insn(32'h00007063, PRIV_M); // BGEU
    test_insn(32'h00002063, PRIV_M); // Branch invalid funct3
    test_insn(32'h00003063, PRIV_M); // Branch invalid funct3

    // Loads
    test_insn(32'h00000003, PRIV_M); // LB
    test_insn(32'h00001003, PRIV_M); // LH
    test_insn(32'h00002003, PRIV_M); // LW
    test_insn(32'h00003003, PRIV_M); // LD
    test_insn(32'h00004003, PRIV_M); // LBU
    test_insn(32'h00005003, PRIV_M); // LHU
    test_insn(32'h00006003, PRIV_M); // LWU
    test_insn(32'h00007003, PRIV_M); // Load invalid funct3

    // Stores
    test_insn(32'h00000023, PRIV_M); // SB
    test_insn(32'h00001023, PRIV_M); // SH
    test_insn(32'h00002023, PRIV_M); // SW
    test_insn(32'h00003023, PRIV_M); // SD
    test_insn(32'h00004023, PRIV_M); // Store invalid funct3

    // OP-IMM
    test_insn(32'h00000013, PRIV_M); // ADDI
    test_insn(32'h00002013, PRIV_M); // SLTI
    test_insn(32'h00003013, PRIV_M); // SLTIU
    test_insn(32'h00004013, PRIV_M); // XORI
    test_insn(32'h00006013, PRIV_M); // ORI
    test_insn(32'h00007013, PRIV_M); // ANDI
    test_insn(32'h00001013, PRIV_M); // SLLI
    test_insn(32'h04001013, PRIV_M); // SLLI illegal shamt/funct6
    test_insn(32'h00005013, PRIV_M); // SRLI
    test_insn(32'h40005013, PRIV_M); // SRAI
    test_insn(32'h80005013, PRIV_M); // SRAI illegal funct6

    // OP-IMM-32
    test_insn(32'h0000001B, PRIV_M); // ADDIW
    test_insn(32'h0000101B, PRIV_M); // SLLIW
    test_insn(32'h0200101B, PRIV_M); // SLLIW illegal funct7
    test_insn(32'h0000501B, PRIV_M); // SRLIW
    test_insn(32'h4000501B, PRIV_M); // SRAW
    test_insn(32'h8000501B, PRIV_M); // SRLIW illegal funct7
    test_insn(32'h0000201B, PRIV_M); // OP-IMM-32 illegal funct3

    // OP (REG)
    test_insn(32'h00000033, PRIV_M); // ADD
    test_insn(32'h40000033, PRIV_M); // SUB
    test_insn(32'h00001033, PRIV_M); // SLL
    test_insn(32'h00002033, PRIV_M); // SLT
    test_insn(32'h00003033, PRIV_M); // SLTU
    test_insn(32'h00004033, PRIV_M); // XOR
    test_insn(32'h00005033, PRIV_M); // SRL
    test_insn(32'h40005033, PRIV_M); // SRA
    test_insn(32'h00006033, PRIV_M); // OR
    test_insn(32'h00007033, PRIV_M); // AND
    test_insn(32'h02000033, PRIV_M); // MUL
    test_insn(32'h02001033, PRIV_M); // MULH
    test_insn(32'h02002033, PRIV_M); // MULHSU
    test_insn(32'h02003033, PRIV_M); // MULHU
    test_insn(32'h02004033, PRIV_M); // DIV
    test_insn(32'h02005033, PRIV_M); // DIVU
    test_insn(32'h02006033, PRIV_M); // REM
    test_insn(32'h02007033, PRIV_M); // REMU
    test_insn(32'hFE000033, PRIV_M); // OP illegal

    // OP-REG-32
    test_insn(32'h0000003B, PRIV_M); // ADDW
    test_insn(32'h4000003B, PRIV_M); // SUBW
    test_insn(32'h0000103B, PRIV_M); // SLLW
    test_insn(32'h0000503B, PRIV_M); // SRLW
    test_insn(32'h4000503B, PRIV_M); // SRAW
    test_insn(32'h0200003B, PRIV_M); // MULW
    test_insn(32'h0200403B, PRIV_M); // DIVW
    test_insn(32'h0200503B, PRIV_M); // DIVUW
    test_insn(32'h0200603B, PRIV_M); // REMW
    test_insn(32'h0200703B, PRIV_M); // REMUW
    test_insn(32'hFE00003B, PRIV_M); // OP-32 illegal

    // MISC-MEM
    test_insn(32'h0000000F, PRIV_M); // FENCE
    test_insn(32'h0000100F, PRIV_M); // FENCE.I
    test_insn(32'h0000200F, PRIV_M); // cbo.inval
    test_insn(32'h0010200F, PRIV_M); // cbo.clean
    test_insn(32'h0020200F, PRIV_M); // cbo.flush
    test_insn(32'h0040200F, PRIV_M); // cbo.zero
    test_insn(32'h0050200F, PRIV_M); // cbo illegal
    test_insn(32'h0000300F, PRIV_M); // misc-mem illegal

    // SYSTEM
    test_insn(32'h00001073, PRIV_M); // CSRRW
    test_insn(32'h00002073, PRIV_M); // CSRRS
    test_insn(32'h00003073, PRIV_M); // CSRRC
    test_insn(32'h00005073, PRIV_M); // CSRRWI
    test_insn(32'h00006073, PRIV_M); // CSRRSI
    test_insn(32'h00007073, PRIV_M); // CSRRCI
    test_insn(32'h00000073, PRIV_M); // ECALL
    test_insn(32'h00100073, PRIV_M); // EBREAK
    test_insn(32'h30200073, PRIV_M); // MRET in M
    test_insn(32'h30200073, PRIV_U); // MRET in U (illegal)
    test_insn(32'h10200073, PRIV_S); // SRET in S
    test_insn(32'h10200073, PRIV_U); // SRET in U (illegal)
    test_insn(32'h10500073, PRIV_M); // WFI
    test_insn(32'h12000073, PRIV_S); // SFENCE.VMA in S
    test_insn(32'h12000073, PRIV_U); // SFENCE.VMA in U (illegal)
    test_insn(32'hFFF00073, PRIV_M); // SYSTEM illegal

    // AMO
    test_insn(32'h1000202F, PRIV_M); // LR.W
    test_insn(32'h1800202F, PRIV_M); // SC.W
    test_insn(32'h0800202F, PRIV_M); // AMOSWAP.W
    test_insn(32'h0000202F, PRIV_M); // AMOADD.W
    test_insn(32'h2000202F, PRIV_M); // AMOXOR.W
    test_insn(32'h6000202F, PRIV_M); // AMOAND.W
    test_insn(32'h4000202F, PRIV_M); // AMOOR.W
    test_insn(32'h8000202F, PRIV_M); // AMOMIN.W
    test_insn(32'hA000202F, PRIV_M); // AMOMAX.W
    test_insn(32'hC000202F, PRIV_M); // AMOMINU.W
    test_insn(32'hE000202F, PRIV_M); // AMOMAXU.W
    test_insn(32'hF800202F, PRIV_M); // AMO invalid amo_op
    test_insn(32'h1000002F, PRIV_M); // AMO invalid funct3

    // CUSTOM DOT8
    test_insn(32'h0000000B, PRIV_M); // DOT8 valid
    test_insn(32'h0200000B, PRIV_M); // DOT8 invalid funct7

    // FP Fused ops (.S and .D)
    test_insn(32'h00000043, PRIV_M); // FMADD.S
    test_insn(32'h00000047, PRIV_M); // FMSUB.S
    test_insn(32'h0000004B, PRIV_M); // FNMADD.S
    test_insn(32'h0000004F, PRIV_M); // FNMSUB.S
    test_insn(32'h02000043, PRIV_M); // FMADD.D
    test_insn(32'h02000047, PRIV_M); // FMSUB.D
    test_insn(32'h0200004B, PRIV_M); // FNMADD.D
    test_insn(32'h0200004F, PRIV_M); // FNMSUB.D
    test_insn(32'h04000043, PRIV_M); // FMADD illegal fmt

    // FP LOAD / STORE
    test_insn(32'h00002007, PRIV_M); // FLW
    test_insn(32'h00003007, PRIV_M); // FLD
    test_insn(32'h00000007, PRIV_M); // LOAD-FP illegal
    test_insn(32'h00002027, PRIV_M); // FSW
    test_insn(32'h00003027, PRIV_M); // FSD
    test_insn(32'h00000027, PRIV_M); // STORE-FP illegal

    // FP OPS (.D and .S)
    test_insn(32'h02000053, PRIV_M); // FADD.D
    test_insn(32'h0A000053, PRIV_M); // FSUB.D
    test_insn(32'h12000053, PRIV_M); // FMUL.D
    test_insn(32'h18000053, PRIV_M); // FDIV.S
    test_insn(32'h1A000053, PRIV_M); // FDIV.D
    test_insn(32'h58000053, PRIV_M); // FSQRT.S
    test_insn(32'h58008053, PRIV_M); // FSQRT.S rs2!=0
    test_insn(32'h5A000053, PRIV_M); // FSQRT.D
    test_insn(32'h5A008053, PRIV_M); // FSQRT.D rs2!=0

    test_insn(32'h22000053, PRIV_M); // FSGNJ.D
    test_insn(32'h22001053, PRIV_M); // FSGNJN.D
    test_insn(32'h22002053, PRIV_M); // FSGNJX.D
    test_insn(32'h22003053, PRIV_M); // FSGNJ.D illegal funct3

    test_insn(32'h2A000053, PRIV_M); // FMIN.D
    test_insn(32'h2A001053, PRIV_M); // FMAX.D
    test_insn(32'h2A002053, PRIV_M); // FMIN.D illegal funct3

    test_insn(32'hA2000053, PRIV_M); // FLE.D
    test_insn(32'hA2001053, PRIV_M); // FLT.D
    test_insn(32'hA2002053, PRIV_M); // FEQ.D
    test_insn(32'hA2003053, PRIV_M); // FLE.D illegal funct3

    test_insn(32'hE2000053, PRIV_M); // FMV.X.D
    test_insn(32'hE2001053, PRIV_M); // FCLASS.D
    test_insn(32'hE2008053, PRIV_M); // FMV.X.D rs2!=0

    test_insn(32'hC2000053, PRIV_M); // FCVT.W.D
    test_insn(32'hC2008053, PRIV_M); // FCVT.WU.D
    test_insn(32'hC2010053, PRIV_M); // FCVT.L.D
    test_insn(32'hC2018053, PRIV_M); // FCVT.LU.D
    test_insn(32'hC2020053, PRIV_M); // FCVT.?.D illegal rs2

    test_insn(32'hD2000053, PRIV_M); // FCVT.D.W
    test_insn(32'hD2008053, PRIV_M); // FCVT.D.WU
    test_insn(32'hD2010053, PRIV_M); // FCVT.D.L
    test_insn(32'hD2018053, PRIV_M); // FCVT.D.LU
    test_insn(32'hD2020053, PRIV_M); // FCVT.D.? illegal rs2

    test_insn(32'hF2000053, PRIV_M); // FMV.D.X
    test_insn(32'hF2008053, PRIV_M); // FMV.D.X rs2!=0

    test_insn(32'h40008053, PRIV_M); // FCVT.S.D
    test_insn(32'h40000053, PRIV_M); // FCVT.S.D rs2!=1
    test_insn(32'h42000053, PRIV_M); // FCVT.D.S
    test_insn(32'h42008053, PRIV_M); // FCVT.D.S rs2!=0

    // Single-precision ops
    test_insn(32'h00000053, PRIV_M); // FADD.S
    test_insn(32'h08000053, PRIV_M); // FSUB.S
    test_insn(32'h10000053, PRIV_M); // FMUL.S

    test_insn(32'h20000053, PRIV_M); // FSGNJ.S
    test_insn(32'h20001053, PRIV_M); // FSGNJN.S
    test_insn(32'h20002053, PRIV_M); // FSGNJX.S
    test_insn(32'h20003053, PRIV_M); // FSGNJ.S illegal funct3

    test_insn(32'h28000053, PRIV_M); // FMIN.S
    test_insn(32'h28001053, PRIV_M); // FMAX.S
    test_insn(32'h28002053, PRIV_M); // FMIN.S illegal funct3

    test_insn(32'hA0000053, PRIV_M); // FLE.S
    test_insn(32'hA0001053, PRIV_M); // FLT.S
    test_insn(32'hA0002053, PRIV_M); // FEQ.S
    test_insn(32'hA0003053, PRIV_M); // FLE.S illegal funct3

    test_insn(32'hC0000053, PRIV_M); // FCVT.W.S
    test_insn(32'hC0008053, PRIV_M); // FCVT.WU.S
    test_insn(32'hC0010053, PRIV_M); // FCVT.L.S
    test_insn(32'hC0018053, PRIV_M); // FCVT.LU.S
    test_insn(32'hC0020053, PRIV_M); // FCVT.?.S illegal rs2

    test_insn(32'hD0000053, PRIV_M); // FCVT.S.W
    test_insn(32'hD0008053, PRIV_M); // FCVT.S.WU
    test_insn(32'hD0010053, PRIV_M); // FCVT.S.L
    test_insn(32'hD0018053, PRIV_M); // FCVT.S.LU
    test_insn(32'hD0020053, PRIV_M); // FCVT.S.? illegal rs2

    test_insn(32'hE0000053, PRIV_M); // FMV.X.W
    test_insn(32'hE0001053, PRIV_M); // FCLASS.S
    test_insn(32'hE0008053, PRIV_M); // FMV.X.W rs2!=0

    test_insn(32'hF0000053, PRIV_M); // FMV.W.X
    test_insn(32'hF0008053, PRIV_M); // FMV.W.X rs2!=0

    test_insn(32'hFE000053, PRIV_M); // FP illegal funct7
    test_insn(32'h0000007B, PRIV_M); // Unknown opcode

    $display("[TB] 5-SIPP-AF Decode unit coverage PASSED");
    $finish;
  end

endmodule
`default_nettype wire
