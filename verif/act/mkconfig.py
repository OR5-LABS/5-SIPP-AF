#!/usr/bin/env python3
"""mkconfig.py <riscv-arch-test checkout> <out dir> <gcc prefix> <sail_riscv_sim>

DUT description of the 5-SIPP-AF v2 core for the RISC-V Architectural Certification Tests: RV64IMAFDC, M/S/U,
Sv39, 8 PMP entries with a 4 KB grain. Run the tests with verif/top/vtop. It starts from the checkout's own cvw-rv64gc description and changes what differs,
so this file is the list of our architectural choices.
"""
import json, os, re, sys, yaml
act, out, gcc, sail = sys.argv[1:5]
src, name = f"{act}/config/cores/cvw/cvw-rv64gc", "sipp-af2"
os.makedirs(out, exist_ok=True)

d = yaml.safe_load(open(f"{src}/cvw-rv64gc.yaml"))
d["name"], d["description"] = name, "5-SIPP-AF v2 (af2_top): RV64IMAFDC, M/S/U, Sv39, 8 PMP entries"
keep = {"I", "M", "A", "F", "D", "C", "Zcd", "Sv39", "Svade", "Zicntr", "Zicsr", "Zifencei", "Zmmul", "Zaamo", "Zalrsc", "Zca", "U", "S", "Sstvala", "Sstvecd", "Ssu64xl", "Svbare", "Sm"}
d["implemented_extensions"] = [e for e in d["implemented_extensions"] if e["name"] in keep]
p = d["params"]
for k in list(p):
    if k.startswith(("HPM_COUNTER", "COUNTINHIBIT", "CACHE_BLOCK", "FORCE_UPGRADE", "MUTABLE_MISA_B")): p.pop(k)
en = [i < 3 for i in range(32)]                       # CY, TM, IR
p.update({
    "LRSC_FAIL_ON_NON_EXACT_LRSC": False, "LRSC_RESERVATION_STRATEGY": "reserve naturally-aligned 64-byte region", "LRSC_MISALIGNED_BEHAVIOR": "always raise misaligned exception",
    "WFI_U_MODE": False, "WFI_FINITE": True, "ASID_WIDTH": 16,
    "SCOUNTENABLE_EN": en, "MCOUNTENABLE_EN": en, "HPM_COUNTER_EN": [False] * 32, "MCOUNTINHIBIT_IMPLEMENTED": False,
    "STVEC_BASE_ALIGNMENT_VECTORED": 4, "MTVEC_BASE_ALIGNMENT_VECTORED": 4,
    "MARCHID_IMPLEMENTED": False, "MIMPID_IMPLEMENTED": False, "VENDOR_ID_BANK": 0, "VENDOR_ID_OFFSET": 0,
    "NUM_PMP_ENTRIES": 16, "NUM_USABLE_PMP_ENTRIES": 8, "PMP_GRANULARITY": 12, "PMA_GRANULARITY": 12,
    "MEDELEG_DELEGATABLE": [bool(0xB3FE >> i & 1) for i in range(64)],
})
for k in ("ARCH_ID_VALUE", "IMP_ID_VALUE", "HPM_EVENTS"): p.pop(k, None)
yaml.safe_dump(d, open(f"{out}/{name}.yaml", "w"), sort_keys=False)

s = open(f"{src}/sail.json").read()
s = re.sub(r"\s//[^\n\"]*$", "", re.sub(r"^\s*//.*$", "", s, flags=re.M), flags=re.M)
j = json.loads(s); b = j["base"]
b["mcountinhibit"]["supported"] = False
b["writable_fiom"] = True
b["writable_hpm_counters"]["value"] = "0x0000_0000"
b["scounteren_writable_bits"]["value"] = b["mcounteren_writable_bits"]["value"] = "0x0000_0007"
b["mtvec"]["vectored"]["base_alignment"] = b["stvec"]["vectored"]["base_alignment"] = 2
for k in ("menvcfg_legal_cbie", "senvcfg_legal_cbie", "henvcfg_legal_cbie"): b["envcfg"][k] = "CBIE_None"
m = j["memory"]
m["pmp"].update({"count": 16, "usable_count": 8, "grain": 10, "na4_supported": False})
m["misaligned"]["exceptions"]["amo"] = m["misaligned"]["exceptions"]["lrsc"] = {"Some": "AlignmentException"}
for r in m["regions"]:
    if r["attributes"]["mem_type"] == "MainMemory": r["attributes"]["supports_cbo_zero"] = False
j["platform"].update({"vendorid": 0, "archid": 0, "impid": 0, "wfi_is_nop": False, "wfi_available_to_user_mode": False, "max_time_to_wait": 0})
j["platform"]["reservation"].update({"reservation_set_size_exp": 6, "require_exact_reservation_addr": False,
                                     "invalidate_on_same_hart_store": False, "invalidate_on_xret": False})
for k, v in j["extensions"].items():
    if isinstance(v, dict) and "supported" in v: v["supported"] = k in keep
j["extensions"]["Svbare"]["sfence_vma_illegal_if_svbare_only"] = False
json.dump(j, open(f"{out}/sail.json", "w"), indent=1)

open(f"{out}/link.ld", "w").write(open(f"{src}/link.ld").read())
h = open(f"{src}/rvmodel_macros.h").read()
a, z = h.index("##### IO #####"), h.index("##### Access Fault #####")
h = h[:a] + """##### IO #####
#define RVMODEL_IO_INIT(_R1, _R2, _R3)
#define RVMODEL_IO_WRITE_STR(_R1, _R2, _R3, _STR_PTR) \\
1: lbu _R1, 0(_STR_PTR) ;\\
  beqz _R1, 3f ;\\
  li _R2, 0x10000000 ;\\
  sw _R1, 0(_R2) ;\\
  addi _STR_PTR, _STR_PTR, 1 ;\\
  j 1b ;\\
3:

""" + h[z:]
a, z = h.index("#define PLIC_BASE_ADDRESS"), h.index("// RVMODEL_SET_SSW_INT")
line = lambda n, off, val: f"#define {n}(_R1, _R2) \\\n  li _R1, {val} ;\\\n  li _R2, 0x100000{off} ;\\\n  sw _R1, 0(_R2) ;\n\n"
h = h[:a] + line("RVMODEL_SET_MEXT_INT", "10", 1) + line("RVMODEL_CLR_MEXT_INT", "10", 0) + line("RVMODEL_SET_SEXT_INT", "18", 1) + line("RVMODEL_CLR_SEXT_INT", "18", 0) + h[z:]
open(f"{out}/rvmodel_macros.h", "w").write(h.replace("Wally has no", "there is no"))
open(f"{out}/test_config.yaml", "w").write(f"""name: {name}
compiler_exe: {gcc}gcc
objdump_exe: {gcc}objdump
ref_model_exe: {sail}
udb_config: {name}.yaml
linker_script: link.ld
dut_include_dir: .
""")
print(out, name)
