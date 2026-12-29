# AXI4_crossbar_top_tb filelist (compile order: pkg -> common -> interface -> slave -> crossbar -> checkers -> TB)
RTL/pkg/AXI4_common_pkg.sv
RTL/pkg/AXI4_crossbar_pkg.sv
RTL/common/syncFifo_fwft.sv
RTL/common/SRAM_dp_mem.sv
RTL/slave/interface/AXI4_EAMonitor.sv
RTL/slave/interface/AXI4_slave_Bus.sv
RTL/slave/interface/AXI4_slave_interface.sv
RTL/slave/AXI4_slave_default.sv
RTL/slave/AXI4_slave_SRAM.sv
RTL/crossbar/AXI4_addrDecoder.sv
RTL/crossbar/AXI4_idScoreboard.sv
RTL/crossbar/AXI4_qosArbiter.sv
RTL/crossbar/AXI4_rrArbiter.sv
RTL/crossbar/AXI4_crossbar_top.sv
src/tb/checkers/AXI4_protocol_chk.sv
src/tb/AXI4_crossbar_top_tb.sv
