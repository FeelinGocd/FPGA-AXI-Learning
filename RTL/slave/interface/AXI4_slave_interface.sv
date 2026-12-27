//==============================================================================
// Module  : AXI4_slave_interface
// Author  : FeelinGood
// Date    : 2026-12-27
// Function: 完整 AXI4 从机协议接口前端（AXI4_slave_Bus + 可选 AXI4_EAMonitor）
//           - 上游：标准 AXI4 五通道（使用 AXI4_common_pkg 打包结构体）
//           - 下游：通用本地 1 拍同步读写接口（完整字节地址，与具体外设/SRAM 解耦）
//           - ENABLE_EAMONITOR = 1：启用独占访问监视器（支持 EXOKAY / 写拦截）
//           - ENABLE_EAMONITOR = 0：裁剪 EAMonitor，零面积开销退化为普通从机
//==============================================================================
module AXI4_slave_interface
    import AXI4_common_pkg::*;
#(
    parameter bit ENABLE_EAMONITOR = 1'b1   // 1: 启用独占访问监视器; 0: 裁剪退化为普通从机
) (
    input  logic                    clk,
    input  logic                    rst_n,

    //--------------------------------------------------------------------------
    // 上游：标准 AXI4 从机五通道
    //--------------------------------------------------------------------------
    input  axi4_aw_t                AXI4_slaveInterface_AW,
    input  logic                    AXI4_slaveInterface_AWVALID,
    output logic                    AXI4_slaveInterface_AWREADY,

    input  axi4_w_t                 AXI4_slaveInterface_W,
    input  logic                    AXI4_slaveInterface_WVALID,
    output logic                    AXI4_slaveInterface_WREADY,

    output axi4_b_t                 AXI4_slaveInterface_B,
    output logic                    AXI4_slaveInterface_BVALID,
    input  logic                    AXI4_slaveInterface_BREADY,

    input  axi4_ar_t                AXI4_slaveInterface_AR,
    input  logic                    AXI4_slaveInterface_ARVALID,
    output logic                    AXI4_slaveInterface_ARREADY,

    output axi4_r_t                 AXI4_slaveInterface_R,
    output logic                    AXI4_slaveInterface_RVALID,
    input  logic                    AXI4_slaveInterface_RREADY,

    //--------------------------------------------------------------------------
    // 下游：通用本地读写接口（1 拍同步读延迟，完整字节地址）
    //--------------------------------------------------------------------------
    output logic                    local_wrEn,
    output logic [AXI4_STRB_W-1:0]  local_wrStrb,
    output logic [AXI4_ADDR_W-1:0]  local_wrAddr,
    output logic [AXI4_DATA_W-1:0]  local_wrData,

    output logic                    local_rdEn,
    output logic [AXI4_ADDR_W-1:0]  local_rdAddr,
    input  logic [AXI4_DATA_W-1:0]  local_rdData
);

//------------------------------------------------------------------------------
// 内部互联线网：AXI4_slave_Bus <-> AXI4_EAMonitor
//------------------------------------------------------------------------------
logic   AXI4_EAMonitor_trig_AR;
logic   AXI4_EAMonitor_trig_AW;
logic   AXI4_EAMonitor_pass;

//------------------------------------------------------------------------------
// 例化 1：AXI4 从机协议状态机（握手、突发地址递增、SLVERR 防呆）
//------------------------------------------------------------------------------
AXI4_slave_Bus #(
    .ENABLE_EAMONITOR               (ENABLE_EAMONITOR)
) u_axi4_bus (
    .clk                            (clk),
    .rst_n                          (rst_n),

    .AXI4_slaveBus_AW               (AXI4_slaveInterface_AW),
    .AXI4_slaveBus_AWVALID          (AXI4_slaveInterface_AWVALID),
    .AXI4_slaveBus_AWREADY          (AXI4_slaveInterface_AWREADY),

    .AXI4_slaveBus_W                (AXI4_slaveInterface_W),
    .AXI4_slaveBus_WVALID           (AXI4_slaveInterface_WVALID),
    .AXI4_slaveBus_WREADY           (AXI4_slaveInterface_WREADY),

    .AXI4_slaveBus_B                (AXI4_slaveInterface_B),
    .AXI4_slaveBus_BVALID           (AXI4_slaveInterface_BVALID),
    .AXI4_slaveBus_BREADY           (AXI4_slaveInterface_BREADY),

    .AXI4_slaveBus_AR               (AXI4_slaveInterface_AR),
    .AXI4_slaveBus_ARVALID          (AXI4_slaveInterface_ARVALID),
    .AXI4_slaveBus_ARREADY          (AXI4_slaveInterface_ARREADY),

    .AXI4_slaveBus_R                (AXI4_slaveInterface_R),
    .AXI4_slaveBus_RVALID           (AXI4_slaveInterface_RVALID),
    .AXI4_slaveBus_RREADY           (AXI4_slaveInterface_RREADY),

    .AXI4_EAMonitor_trig_AR         (AXI4_EAMonitor_trig_AR),
    .AXI4_EAMonitor_trig_AW         (AXI4_EAMonitor_trig_AW),
    .AXI4_EAMonitor_pass            (AXI4_EAMonitor_pass),

    .local_wrEn                     (local_wrEn),
    .local_wrStrb                   (local_wrStrb),
    .local_wrAddr                   (local_wrAddr),
    .local_wrData                   (local_wrData),

    .local_rdEn                     (local_rdEn),
    .local_rdAddr                   (local_rdAddr),
    .local_rdData                   (local_rdData)
);

//------------------------------------------------------------------------------
// 例化 2：独占访问监视器（ENABLE_EAMONITOR = 0 时自动裁剪不占任何逻辑资源）
//------------------------------------------------------------------------------
generate
    if (ENABLE_EAMONITOR) begin : gen_eamonitor
        AXI4_EAMonitor u_eamonitor (
            .clk                    (clk),
            .rst_n                  (rst_n),
            .AXI4_EAMonitor_trig_AR (AXI4_EAMonitor_trig_AR),
            .AXI4_EAMonitor_AR      (AXI4_slaveInterface_AR),
            .AXI4_EAMonitor_trig_AW (AXI4_EAMonitor_trig_AW),
            .AXI4_EAMonitor_AW      (AXI4_slaveInterface_AW),
            .AXI4_EAMonitor_pass    (AXI4_EAMonitor_pass)
        );
    end
    else begin : gen_no_eamonitor
        assign AXI4_EAMonitor_pass = 1'b1;
    end
endgenerate

endmodule
