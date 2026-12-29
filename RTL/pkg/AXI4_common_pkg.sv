//==============================================================================
// Package : AXI4_common_pkg
// Author  : FeelinGood
// Date    : 2026-12-26
// Function: AXI4 协议通用编码枚举、五通道打包结构体与可综合纯函数库
//           - 定义协议固定编码：AxBURST / xRESP / AxLOCK
//           - 定义五通道 packed struct（axi4_aw_t / w_t / b_t / ar_t / r_t），大幅简化模块端口
//           - 提供公共可综合纯函数：突发下一拍地址计算（FIXED/INCR/WRAP）与 4KB 边界检查
//           - 注意：编译时必须排在所有 import 本包的模块之前
//==============================================================================
package AXI4_common_pkg;

//------------------------------------------------------------------------------
// 默认总线位宽参数（供五通道打包结构体统一引用）
//------------------------------------------------------------------------------
localparam int AXI4_ID_W    = 4;
localparam int AXI4_NUM_IDS = 1 << AXI4_ID_W;
localparam int AXI4_ADDR_W  = 32;
localparam int AXI4_DATA_W  = 32;
localparam int AXI4_STRB_W  = AXI4_DATA_W / 8;

//------------------------------------------------------------------------------
// 突发类型编码（AWBURST / ARBURST）
//------------------------------------------------------------------------------
typedef enum logic [1:0] {
    AXI4_BURST_FIXED = 2'b00,   // 固定地址（适用于 FIFO 寄存器口）
    AXI4_BURST_INCR  = 2'b01,   // 地址递增（最常用，存储器与外设）
    AXI4_BURST_WRAP  = 2'b10    // 回绕突发（适用于 Cache Line 填充）
} axi4_burst_e;

//------------------------------------------------------------------------------
// 响应码编码（BRESP / RRESP）
//------------------------------------------------------------------------------
typedef enum logic [1:0] {
    AXI4_RESP_OKAY   = 2'b00,   // 普通访问成功，或独占访问失败
    AXI4_RESP_EXOKAY = 2'b01,   // 独占访问成功
    AXI4_RESP_SLVERR = 2'b10,   // 从机内部错误（如非法写只读寄存器、越界）
    AXI4_RESP_DECERR = 2'b11    // 地址译码错误（Default Slave 专用）
} axi4_resp_e;

//------------------------------------------------------------------------------
// 原子访问类型（AWLOCK / ARLOCK，AXI4 仅 1 bit）
//------------------------------------------------------------------------------
typedef enum logic {
    AXI4_LOCK_NORMAL = 1'b0,    // 普通访问
    AXI4_LOCK_EXCL   = 1'b1     // 独占访问（对应 CPU 的 LDREX / STREX）
} axi4_lock_e;

//------------------------------------------------------------------------------
// AXI4 五通道打包结构体（不含 VALID / READY 握手线，可直接塞进 Skid Buffer / FIFO）
//------------------------------------------------------------------------------
typedef struct packed {
    logic [AXI4_ID_W-1:0]   id;
    logic [AXI4_ADDR_W-1:0] addr;
    logic [7:0]             len;
    logic [2:0]             size;
    logic [1:0]             burst;
    logic                   lock;
    logic [3:0]             cache;
    logic [2:0]             prot;
    logic [3:0]             qos;
    logic [3:0]             region;
} axi4_aw_t;

typedef struct packed {
    logic [AXI4_DATA_W-1:0] data;
    logic [AXI4_STRB_W-1:0] strb;
    logic                   last;
} axi4_w_t;

typedef struct packed {
    logic [AXI4_ID_W-1:0]   id;
    logic [1:0]             resp;
} axi4_b_t;

typedef struct packed {
    logic [AXI4_ID_W-1:0]   id;
    logic [AXI4_ADDR_W-1:0] addr;
    logic [7:0]             len;
    logic [2:0]             size;
    logic [1:0]             burst;
    logic                   lock;
    logic [3:0]             cache;
    logic [2:0]             prot;
    logic [3:0]             qos;
    logic [3:0]             region;
} axi4_ar_t;

typedef struct packed {
    logic [AXI4_ID_W-1:0]   id;
    logic [AXI4_DATA_W-1:0] data;
    logic [1:0]             resp;
    logic                   last;
} axi4_r_t;

//------------------------------------------------------------------------------
// 公共可综合纯函数：计算突发传输的下一拍地址（严格符合 ARM AXI4 A3.4.1）
//   - FIXED : 地址保持不变
//   - INCR  : 先按 AxSIZE 对齐再加 1 拍字节数（自动兼容非对齐首拍！）
//   - WRAP  : 在 (AxLEN+1)*2^AxSIZE 边界内回绕（AXI4 规定 WRAP 长度为 2/4/8/16）
//------------------------------------------------------------------------------
function automatic logic [31:0] axi4_next_addr(
    input logic [31:0] curr_addr,
    input logic [2:0]  axsize,
    input logic [7:0]  axlen,
    input logic [1:0]  axburst
);
    logic [31:0] aligned_next;
    logic [31:0] wrap_mask;

    aligned_next = ((curr_addr >> axsize) + 32'd1) << axsize;
    wrap_mask    = (({24'd0, axlen} + 32'd1) << axsize) - 32'd1;

    case (axi4_burst_e'(axburst))
        AXI4_BURST_FIXED: return curr_addr;
        AXI4_BURST_INCR : return aligned_next;
        AXI4_BURST_WRAP : return (curr_addr & ~wrap_mask) | (aligned_next & wrap_mask);
        default         : return aligned_next;
    endcase
endfunction

//------------------------------------------------------------------------------
// 公共可综合纯函数：判断一笔 INCR 突发是否跨越 4 KB 地址边界
//   - 返回 1 表示非法跨界（4 KB 边界即地址高 20 位 [31:12] 发生变化）
//------------------------------------------------------------------------------
function automatic logic axi4_crosses_4kb(
    input logic [31:0] start_addr,
    input logic [2:0]  axsize,
    input logic [7:0]  axlen,
    input logic [1:0]  axburst
);
    logic [31:0] aligned_start;
    logic [31:0] last_beat_addr;

    if (axi4_burst_e'(axburst) != AXI4_BURST_INCR) begin
        return 1'b0;
    end
    else begin
        aligned_start  = (start_addr >> axsize) << axsize;
        last_beat_addr = aligned_start + ({24'd0, axlen} << axsize);
        return (last_beat_addr[31:12] != start_addr[31:12]);
    end
endfunction

endpackage
