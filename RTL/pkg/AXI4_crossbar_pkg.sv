//==============================================================================
// Package : AXI4_crossbar_pkg
// Author  : FeelinGood
// Date    : 2026-12-29
// Function: AXI4 Crossbar 片上互联全局配置包（拓扑规模、仲裁/保序参数与地址地图）
//           - 全工程唯一维护处：增减主/从机、调整地址窗口或 QoS/在途参数时只需改本文件
//           - AXI4_addrDecoder / AXI4_qosArbiter / AXI4_rrArbiter /
//             AXI4_idScoreboard / AXI4_crossbar_top 均直接引用
//           - 编译顺序：排在 AXI4_common_pkg.sv 之后、所有 crossbar 模块之前
//==============================================================================
package AXI4_crossbar_pkg;

import AXI4_common_pkg::*;

//------------------------------------------------------------------------------
// 1. 主/从机拓扑规模与多主 ID 位域约定
//    - 末尾从机编号（AXI4_DEFAULT_SLAVE_ID）固定留给内置 Default Slave，对外隐藏
//    - 多主 ID 约定：主/从统一使用 AXI4_ID_W 位宽；高 AXI4_MASTER_ID_W 位由 Crossbar
//      覆盖写入来源主机号，各主机发单仅允许使用低 AXI4_LOCAL_ID_W 位（超界由断言拦截）；
//      主机扩容导致 AXI4_LOCAL_ID_W 不足时，直接调大 AXI4_common_pkg::AXI4_ID_W 即可
//------------------------------------------------------------------------------
localparam int AXI4_NUM_MASTERS      = 2;
localparam int AXI4_MASTER_ID_W      = $clog2(AXI4_NUM_MASTERS);
localparam int AXI4_LOCAL_ID_W       = AXI4_ID_W - AXI4_MASTER_ID_W;

localparam int AXI4_NUM_SLAVES       = 2;
localparam int AXI4_DEFAULT_SLAVE_ID = AXI4_NUM_SLAVES;                 // 内置 Default Slave 槽位号
localparam int AXI4_TOTAL_SLAVES     = AXI4_NUM_SLAVES + 1;             // 有效从机 + 1 个内置 Default Slave
localparam int AXI4_SLAVE_ID_W       = $clog2(AXI4_TOTAL_SLAVES);

//------------------------------------------------------------------------------
// 2. QoS 仲裁与 ID 记分牌参数
//------------------------------------------------------------------------------
localparam int AXI4_QOS_AGE_MAX      = 16;
localparam int AXI4_QOS_AGE_W        = $clog2(AXI4_QOS_AGE_MAX + 1);

localparam int AXI4_MAX_OUTSTANDING  = 15;
localparam int AXI4_OUTSTANDING_W    = $clog2(AXI4_MAX_OUTSTANDING + 1);

//------------------------------------------------------------------------------
// 3. 地址译码规则结构体与全片地址映射表
//    索引越小优先级越高（Rule 0 > Rule 1 > ...）
//    - Slave 0 (SRAM 0) : 0x0000_0000 ~ 0x0000_0FFF (Region 0)
//                         0x1000_0000 ~ 0x1000_0FFF (Region 1)
//    - Slave 1 (SRAM 1) : 0x2000_0000 ~ 0x2000_0FFF (Region 0)
//                         0x2000_1000 ~ 0x2000_1FFF (Region 1)
//    - 未命中上述任何区间 -> 自动路由至 Default Slave（AXI4_DEFAULT_SLAVE_ID）
//------------------------------------------------------------------------------
localparam int AXI4_NUM_RULES        = 4;

typedef struct packed {
    logic [AXI4_ADDR_W-1:0]     start_addr; // 窗口起始字节地址（闭区间左端点）
    logic [AXI4_ADDR_W-1:0]     end_addr;   // 窗口结束字节地址（闭区间右端点）
    logic [AXI4_SLAVE_ID_W-1:0] slave_id;   // 命中的目标从机编号
    logic [3:0]                 region;     // 命中窗口对应的 AxREGION 编号（0 ~ 15）
} axi4_addr_rule_t;

localparam axi4_addr_rule_t AXI4_ADDR_MAP [0:AXI4_NUM_RULES-1] = '{
    '{start_addr: 32'h0000_0000, end_addr: 32'h0000_0FFF, slave_id: AXI4_SLAVE_ID_W'(0), region: 4'd0},
    '{start_addr: 32'h1000_0000, end_addr: 32'h1000_0FFF, slave_id: AXI4_SLAVE_ID_W'(0), region: 4'd1},
    '{start_addr: 32'h2000_0000, end_addr: 32'h2000_0FFF, slave_id: AXI4_SLAVE_ID_W'(1), region: 4'd0},
    '{start_addr: 32'h2000_1000, end_addr: 32'h2000_1FFF, slave_id: AXI4_SLAVE_ID_W'(1), region: 4'd1}
};

endpackage
