//==============================================================================
// Module  : AXI4_EAMonitor
// Author  : FeelinGood
// Date    : 2026-12-27
// Function: AXI4 从机独占访问监视器（Exclusive Access Monitor，ARM AXI4 A7.2）
//           - 仅用于从机侧（主机无需例化），旁路监听合法 AR / AW 握手
//           - 按 Master ID（0 ~ 2^AXI4_ID_W-1）维护 16 行独占读地址区间表
//           - 输出 AXI4_EAMonitor_pass：
//               * 普通写（AW.lock==0）        -> 1（允许写入）
//               * 独占写（AW.lock==1）且命中  -> 1（允许写入，从机回 EXOKAY）
//               * 独占写（AW.lock==1）未命中  -> 0（禁止写入，从机回 OKAY）
//
//  输入 AR + trig_AR                           输入 AW + trig_AW
//          │                                           │
//          ▼                                           ▼
//   [第 2 块] 算读字节区间                       [第 2 块] 算写字节区间
//   [read_startAddr, read_endAddr]              [write_startAddr, write_endAddr]
//          │                                           │
//          │                                           ▼
//          │                                    [第 3 块] 拿 AW.id 查第 1 块的表
//          │                                      ├─ 普通写     -> pass = 1
//          │                                      ├─ 独占写命中 -> pass = 1
//          │                                      └─ 独占写未中 -> pass = 0
//          │                                           │
//          │                                           ├──► 输出 AXI4_EAMonitor_pass 给 Bus
//          │                                           ▼
//          │                                    write_commit = trig_AW && pass
//          │                                           │
//          └─────────────────────┬─────────────────────┘
//                                ▼
//                  [第 4 块 always_ff 更新第 1 块的表]
//                    • 事件 1（独占读）  -> 记入 AR.id 行（若同拍撞写则 valid=0）
//                    • 事件 2（独占写中）-> 清零 AW.id 行
//                    • 事件 3（有效写）  -> 扫 16 行，写区间跟谁重叠就把谁 valid=0
//==============================================================================
module AXI4_EAMonitor
    import AXI4_common_pkg::*;
(
    input  logic        clk,
    input  logic        rst_n,

    // 读通道监听口（仅在合法 AR 握手当拍拉高 trig_AR）
    input  logic        AXI4_EAMonitor_trig_AR,
    input  axi4_ar_t    AXI4_EAMonitor_AR,

    // 写通道监听口（仅在合法 AW 握手当拍拉高 trig_AW）
    input  logic        AXI4_EAMonitor_trig_AW,
    input  axi4_aw_t    AXI4_EAMonitor_AW,

    // 写放行输出（纯组合逻辑，无 Bus->EAM->Bus 组合环路）
    output logic        AXI4_EAMonitor_pass
);

//------------------------------------------------------------------------------
// 1. 监视记录表（按 ID 分槽：每个 ID 同一时间仅监视 1 段字节区间）
//------------------------------------------------------------------------------
localparam int NUM_IDS = 1 << AXI4_ID_W;

logic [NUM_IDS-1:0]         monitor_valid;                  // 槽位有效标志
logic [AXI4_ADDR_W-1:0]     monitor_startAddr [0:NUM_IDS-1];// 独占读起始字节地址
logic [AXI4_ADDR_W-1:0]     monitor_endAddr   [0:NUM_IDS-1];// 独占读结束字节地址
logic [7:0]                 monitor_len       [0:NUM_IDS-1];// 独占读突发长度 ARLEN
logic [2:0]                 monitor_size      [0:NUM_IDS-1];// 独占读单拍位宽 ARSIZE

//------------------------------------------------------------------------------
// 2. 读写独占属性与字节地址区间计算（同类逻辑集中计算）
//------------------------------------------------------------------------------
logic                       read_isExclusive;
logic                       write_isExclusive;
logic [AXI4_ADDR_W-1:0]     read_startAddr;
logic [AXI4_ADDR_W-1:0]     read_endAddr;
logic [AXI4_ADDR_W-1:0]     write_startAddr;
logic [AXI4_ADDR_W-1:0]     write_endAddr;

assign read_isExclusive     = (axi4_lock_e'(AXI4_EAMonitor_AR.lock) == AXI4_LOCK_EXCL);
assign write_isExclusive    = (axi4_lock_e'(AXI4_EAMonitor_AW.lock) == AXI4_LOCK_EXCL);

logic [AXI4_ADDR_W-1:0]     read_totalBytes;
logic [AXI4_ADDR_W-1:0]     write_beatBytes;
logic [AXI4_ADDR_W-1:0]     write_totalBytes;
logic [AXI4_ADDR_W-1:0]     write_alignedStart;
logic [AXI4_ADDR_W-1:0]     write_wrapMask;

// 读区间（独占读必按总字节对齐）
assign  read_totalBytes     = ({24'd0, AXI4_EAMonitor_AR.len} + 32'd1) << AXI4_EAMonitor_AR.size;
assign  read_startAddr      = AXI4_EAMonitor_AR.addr;
assign  read_endAddr        = AXI4_EAMonitor_AR.addr + read_totalBytes - 32'd1;

// 写区间（兼容 FIXED / INCR / WRAP 三种突发）
assign  write_beatBytes     = 32'd1 << AXI4_EAMonitor_AW.size;
assign  write_totalBytes    = ({24'd0, AXI4_EAMonitor_AW.len} + 32'd1) << AXI4_EAMonitor_AW.size;
assign  write_alignedStart  = (AXI4_EAMonitor_AW.addr >> AXI4_EAMonitor_AW.size) << AXI4_EAMonitor_AW.size;
assign  write_wrapMask      = write_totalBytes - 32'd1;

// 计算本次 AR / AW 事务覆盖的字节地址闭区间 [startAddr, endAddr]
always_comb begin    
    case (axi4_burst_e'(AXI4_EAMonitor_AW.burst))
        AXI4_BURST_FIXED: begin
            write_startAddr = write_alignedStart;
            write_endAddr   = write_alignedStart + write_beatBytes - 32'd1;
        end
        AXI4_BURST_WRAP: begin
            write_startAddr = AXI4_EAMonitor_AW.addr & ~write_wrapMask;
            write_endAddr   = write_startAddr + write_totalBytes - 32'd1;
        end
        default: begin // AXI4_BURST_INCR
            write_startAddr = write_alignedStart;
            write_endAddr   = write_alignedStart + write_totalBytes - 32'd1;
        end
    endcase
end

//------------------------------------------------------------------------------
// 3. 独占写查表、放行输出与冲突判定
//------------------------------------------------------------------------------
logic                       write_exclusiveHit; // 独占写命中同 ID 记录（addr/len/size 全等）
logic                       write_commit;       // 本拍 AW 握手且放行（将真实修改后端数据）
logic                       sameCycle_conflict; // 同拍既有独占读、又有放行写与其区间重叠

assign write_exclusiveHit   =   monitor_valid[AXI4_EAMonitor_AW.id] &&
                                (monitor_startAddr[AXI4_EAMonitor_AW.id] == AXI4_EAMonitor_AW.addr) &&
                                (monitor_len      [AXI4_EAMonitor_AW.id] == AXI4_EAMonitor_AW.len)  &&
                                (monitor_size     [AXI4_EAMonitor_AW.id] == AXI4_EAMonitor_AW.size);

// 普通写一律放行(1)；独占写仅命中时放行(1)，未命中时拦截(0)
assign AXI4_EAMonitor_pass  =   !write_isExclusive || write_exclusiveHit;

// 本拍真正会改写后端存储的写事件（失败的独占写不会触发清表）
assign write_commit         =   AXI4_EAMonitor_trig_AW && AXI4_EAMonitor_pass;

// 若同拍读写并发且地址区间重叠，独占读新登记当拍直接置无效
assign sameCycle_conflict   =   write_commit &&
                                (write_startAddr <= read_endAddr) &&
                                (write_endAddr   >= read_startAddr);

//------------------------------------------------------------------------------
// 4. 时序逻辑：维护 16 行监视表
//------------------------------------------------------------------------------
always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        monitor_valid <= '0;
    end
    else begin
        // 事件 1：独占读登记（写入/覆盖当前 AR.id 槽位）
        if (AXI4_EAMonitor_trig_AR && read_isExclusive) begin
            monitor_valid    [AXI4_EAMonitor_AR.id] <= !sameCycle_conflict;
            monitor_startAddr[AXI4_EAMonitor_AR.id] <= read_startAddr;
            monitor_endAddr  [AXI4_EAMonitor_AR.id] <= read_endAddr;
            monitor_len      [AXI4_EAMonitor_AR.id] <= AXI4_EAMonitor_AR.len;
            monitor_size     [AXI4_EAMonitor_AR.id] <= AXI4_EAMonitor_AR.size;
        end

        // 事件 2：独占写命中消费（清零自身槽位，防止同一凭证重复通过）
        if (AXI4_EAMonitor_trig_AW && write_isExclusive && write_exclusiveHit) begin
            monitor_valid[AXI4_EAMonitor_AW.id] <= 1'b0;
        end

        // 事件 3：有效写碰撞清零（扫描全部 16 槽，地址区间有交集的一律作废）
        if (write_commit) begin
            for (int i = 0; i < NUM_IDS; i++) begin
                if (monitor_valid[i] &&
                    (write_startAddr <= monitor_endAddr[i]) &&
                    (write_endAddr   >= monitor_startAddr[i])) begin
                    monitor_valid[i] <= 1'b0;
                end
            end
        end
    end
end

endmodule
