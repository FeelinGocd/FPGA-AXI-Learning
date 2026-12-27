//==============================================================================
// Module  : AXI4_slave_SRAM
// Author  : FeelinGood
// Date    : 2026-12-27
// Function: 完整 AXI4 片上 SRAM 从机（协议接口前端与存储内核结构化拼装）
//           - 前端：AXI4_slave_interface（AXI4_slave_Bus + 可选 AXI4_EAMonitor）
//           - 内核：SRAM_dp_mem（纯 1 拍同步双口存储体，可无缝替换 FPGA BRAM IP）
//==============================================================================
module AXI4_slave_SRAM
    import AXI4_common_pkg::*;
#(
    parameter int MEM_ADDR_W       = 10,    // 字地址位宽（10 -> 1024 字 = 4 KB）
    parameter bit ENABLE_EAMONITOR = 1'b1   // 1: 支持独占访问; 0: 退化为普通 SRAM 从机
) (
    input  logic        clk,
    input  logic        rst_n,

    //--------------------------------------------------------------------------
    // AXI4 从机侧（五通道打包结构体）
    //--------------------------------------------------------------------------
    input  axi4_aw_t    AXI4_SRAM_AW,
    input  logic        AXI4_SRAM_AWVALID,
    output logic        AXI4_SRAM_AWREADY,

    input  axi4_w_t     AXI4_SRAM_W,
    input  logic        AXI4_SRAM_WVALID,
    output logic        AXI4_SRAM_WREADY,

    output axi4_b_t     AXI4_SRAM_B,
    output logic        AXI4_SRAM_BVALID,
    input  logic        AXI4_SRAM_BREADY,

    input  axi4_ar_t    AXI4_SRAM_AR,
    input  logic        AXI4_SRAM_ARVALID,
    output logic        AXI4_SRAM_ARREADY,

    output axi4_r_t     AXI4_SRAM_R,
    output logic        AXI4_SRAM_RVALID,
    input  logic        AXI4_SRAM_RREADY
);

localparam int ADDR_LSB = $clog2(AXI4_STRB_W);

//------------------------------------------------------------------------------
// 内部互联线网：AXI4_slave_interface <-> SRAM_dp_mem
//------------------------------------------------------------------------------
logic                   local_wrEn;
logic [AXI4_STRB_W-1:0] local_wrStrb;
logic [AXI4_ADDR_W-1:0] local_wrAddr;
logic [AXI4_DATA_W-1:0] local_wrData;

logic                   local_rdEn;
logic [AXI4_ADDR_W-1:0] local_rdAddr;
logic [AXI4_DATA_W-1:0] local_rdData;

//------------------------------------------------------------------------------
// 例化 1：完整 AXI4 从机协议接口前端（含 Bus + 可选 EAMonitor）
//------------------------------------------------------------------------------
AXI4_slave_interface #(
    .ENABLE_EAMONITOR            (ENABLE_EAMONITOR)
) u_axi4_interface (
    .clk                         (clk),
    .rst_n                       (rst_n),

    .AXI4_slaveInterface_AW      (AXI4_SRAM_AW),
    .AXI4_slaveInterface_AWVALID (AXI4_SRAM_AWVALID),
    .AXI4_slaveInterface_AWREADY (AXI4_SRAM_AWREADY),

    .AXI4_slaveInterface_W       (AXI4_SRAM_W),
    .AXI4_slaveInterface_WVALID  (AXI4_SRAM_WVALID),
    .AXI4_slaveInterface_WREADY  (AXI4_SRAM_WREADY),

    .AXI4_slaveInterface_B       (AXI4_SRAM_B),
    .AXI4_slaveInterface_BVALID  (AXI4_SRAM_BVALID),
    .AXI4_slaveInterface_BREADY  (AXI4_SRAM_BREADY),

    .AXI4_slaveInterface_AR      (AXI4_SRAM_AR),
    .AXI4_slaveInterface_ARVALID (AXI4_SRAM_ARVALID),
    .AXI4_slaveInterface_ARREADY (AXI4_SRAM_ARREADY),

    .AXI4_slaveInterface_R       (AXI4_SRAM_R),
    .AXI4_slaveInterface_RVALID  (AXI4_SRAM_RVALID),
    .AXI4_slaveInterface_RREADY  (AXI4_SRAM_RREADY),

    .local_wrEn                  (local_wrEn),
    .local_wrStrb                (local_wrStrb),
    .local_wrAddr                (local_wrAddr),
    .local_wrData                (local_wrData),

    .local_rdEn                  (local_rdEn),
    .local_rdAddr                (local_rdAddr),
    .local_rdData                (local_rdData)
);

//------------------------------------------------------------------------------
// 例化 2：纯同步双口 SRAM 存储体（按字地址截位接入）
//------------------------------------------------------------------------------
SRAM_dp_mem #(
    .DATA_W                      (AXI4_DATA_W),
    .ADDR_W                      (MEM_ADDR_W)
) u_sram_mem (
    .clk                         (clk),
    .SRAM_wrEn                   (local_wrEn),
    .SRAM_wrStrb                 (local_wrStrb),
    .SRAM_wrAddr                 (local_wrAddr[ADDR_LSB +: MEM_ADDR_W]),
    .SRAM_wrData                 (local_wrData),
    .SRAM_rdEn                   (local_rdEn),
    .SRAM_rdAddr                 (local_rdAddr[ADDR_LSB +: MEM_ADDR_W]),
    .SRAM_rdData                 (local_rdData)
);

endmodule
