//==============================================================================
// Module  : AXI4_idScoreboard
// Author  : FeelinGood
// Date    : 2026-12-28
// Function: AXI4 跨从机同 ID 保序记分牌（每个 Master 的读/写通道各挂 1 个）
//           - 按 ID（0 ~ 15）记录当前在途事务数（Scoreboard_pendingTask_r）
//             与锁定的目标外设编号（Scoreboard_slaveID_r）
//           - 同一 ID 跨不同外设访问时拉低 allow 拦截，待旧外设全部返回后再放行
//==============================================================================
module AXI4_idScoreboard
    import AXI4_common_pkg::*,
           AXI4_crossbar_pkg::*;
(
    input  logic                        clk,
    input  logic                        rst_n,

    // 地址通道入口（直连 AW/AR 的 AxID 与 AXI4_addrDecoder 的 slaveId）
    input  logic [AXI4_ID_W-1:0]        AXI4_idScoreboard_AxID,     // 对应 AW.id / AR.id
    input  logic [AXI4_SLAVE_ID_W-1:0]  AXI4_idScoreboard_slaveId,  // 直连 AXI4_addrDecoder_slaveId
    output logic                        AXI4_idScoreboard_allow,    // 1 = 放行; 0 = 拦截
    input  logic                        AXI4_idScoreboard_AxTrig,   // AW/AR 握手成交脉冲（计数 +1）

    // 响应通道销账口（直连 B/R 的 BID/RID）
    input  logic                        AXI4_idScoreboard_respTrig, // B 或 RLAST 握手完成脉冲（计数 -1）
    input  logic [AXI4_ID_W-1:0]        AXI4_idScoreboard_respID    // 对应 B.id / R.id
);

//------------------------------------------------------------------------------
// 16 个 ID 事务槽位：每槽记录“锁定的外设编号”与“该外设下在途事务次数”
//------------------------------------------------------------------------------
logic [AXI4_NUM_IDS-1:0][AXI4_SLAVE_ID_W-1:0]    Scoreboard_slaveID_r;
logic [AXI4_NUM_IDS-1:0][AXI4_OUTSTANDING_W-1:0] Scoreboard_pendingTask_r;

//------------------------------------------------------------------------------
// 1. 组合查表：槽空(==0) 或 命中同一外设且未满上限 -> 放行(1)，否则拦截(0)
//------------------------------------------------------------------------------
assign AXI4_idScoreboard_allow =
    (Scoreboard_pendingTask_r[AXI4_idScoreboard_AxID] == '0) ||
    ((Scoreboard_slaveID_r[AXI4_idScoreboard_AxID] == AXI4_idScoreboard_slaveId) &&
     (Scoreboard_pendingTask_r[AXI4_idScoreboard_AxID] < AXI4_OUTSTANDING_W'(AXI4_MAX_OUTSTANDING)));

//------------------------------------------------------------------------------
// 2. 时序记账：按 {AxTrig, respTrig} 四种组合更新槽位计数与外设编号
//------------------------------------------------------------------------------
always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        Scoreboard_slaveID_r     <= '0;
        Scoreboard_pendingTask_r <= '0;
    end
    else begin
        case ({AXI4_idScoreboard_AxTrig, AXI4_idScoreboard_respTrig})
            2'b10: begin // 只发新单：AxID 槽计数 +1，锁定目标外设号
                Scoreboard_pendingTask_r[AXI4_idScoreboard_AxID]<= Scoreboard_pendingTask_r[AXI4_idScoreboard_AxID] + 1'b1;
                Scoreboard_slaveID_r[AXI4_idScoreboard_AxID]    <= AXI4_idScoreboard_slaveId;
            end
            2'b01: begin // 只回旧单：respID 槽计数 -1
                Scoreboard_pendingTask_r[AXI4_idScoreboard_respID] <= Scoreboard_pendingTask_r[AXI4_idScoreboard_respID] - 1'b1;
            end
            2'b11: begin // 同拍既发又回：不同 ID 各加各减；同 ID 抵消不变
                Scoreboard_slaveID_r[AXI4_idScoreboard_AxID]    <= AXI4_idScoreboard_slaveId;
                if (AXI4_idScoreboard_AxID != AXI4_idScoreboard_respID) begin
                    Scoreboard_pendingTask_r[AXI4_idScoreboard_AxID]   <= Scoreboard_pendingTask_r[AXI4_idScoreboard_AxID]   + 1'b1;
                    Scoreboard_pendingTask_r[AXI4_idScoreboard_respID] <= Scoreboard_pendingTask_r[AXI4_idScoreboard_respID] - 1'b1;
                end
            end
            default: ; // 2'b00：保持不变
        endcase
    end
end

endmodule
