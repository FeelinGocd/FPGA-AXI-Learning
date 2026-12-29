//==============================================================================
// Module  : AXI4_rrArbiter
// Author  : FeelinGood
// Date    : 2026-12-29
// Function: AXI4 响应通道纯轮询仲裁器（专用于 Crossbar 的 B / R 回传合路）
//           - 在全部从机（AXI4_NUM_SLAVES 个有效从机 + 1 个内置 Default Slave）中公平轮询
//           - 无 QoS、无老化，仅保留顺时针 Round-Robin 轮询与下游 ready=0 反压锁定
//           - 下游反压期间严格锁死当前获胜从机直至握手完成，满足 AXI4 稳定铁律
//==============================================================================
module AXI4_rrArbiter
    import AXI4_crossbar_pkg::*;
(
    input  logic                          clk,
    input  logic                          rst_n,

    // 各从机（0 ~ AXI4_NUM_SLAVES-1 及 Default Slave）发往同一 Master 的响应请求
    input  logic [AXI4_TOTAL_SLAVES-1:0]  AXI4_rrArbiter_req,

    // 下游 Master 侧的响应就绪信号（直连 BREADY / RREADY）
    input  logic                          AXI4_rrArbiter_ready,

    // 仲裁输出
    output logic                          AXI4_rrArbiter_grantValid, // 1 = 有合法响应选中
    output logic [AXI4_TOTAL_SLAVES-1:0]  AXI4_rrArbiter_grant,      // 独热码授权（反馈给对应从机）
    output logic [AXI4_SLAVE_ID_W-1:0]    AXI4_rrArbiter_grantId     // 获胜从机编号（驱动响应 MUX）
);

//------------------------------------------------------------------------------
// 内部信号声明
//------------------------------------------------------------------------------
logic [AXI4_TOTAL_SLAVES-1:0] rr_grant;
logic [AXI4_SLAVE_ID_W-1:0]   rr_grantId;
logic                         rr_grantValid;

logic [AXI4_SLAVE_ID_W-1:0]   rr_lastGrantId;
logic [AXI4_TOTAL_SLAVES-1:0] rr_grant_r;
logic [AXI4_SLAVE_ID_W-1:0]   rr_grantId_r;
logic                         rr_holdFlag_r;

//------------------------------------------------------------------------------
// 出口 MUX：反压锁定期间死锁旧赢家，否则输出本拍新仲裁结果
//------------------------------------------------------------------------------
assign AXI4_rrArbiter_grantValid = rr_holdFlag_r ? 1'b1         : rr_grantValid;
assign AXI4_rrArbiter_grant      = rr_holdFlag_r ? rr_grant_r   : rr_grant;
assign AXI4_rrArbiter_grantId    = rr_holdFlag_r ? rr_grantId_r : rr_grantId;

//------------------------------------------------------------------------------
// 顺时针 Round-Robin 轮询：先从 lastGrantId 往上找，找不到再绕回从 0 往上找
//------------------------------------------------------------------------------
always_comb begin
    rr_grant      = '0;
    rr_grantId    = '0;
    rr_grantValid = 1'b0;

    // 1. 高优先段：从 rr_lastGrantId + 1 往上找第一个 1
    for (int k = 0; k < AXI4_TOTAL_SLAVES; k++) begin
        if (!rr_grantValid && AXI4_rrArbiter_req[k] && (k > int'(rr_lastGrantId))) begin
            rr_grantValid = 1'b1;
            rr_grantId    = AXI4_SLAVE_ID_W'(k);
        end
    end

    // 2. 低优先段：绕回从 0 往上找第一个 1
    for (int k = 0; k < AXI4_TOTAL_SLAVES; k++) begin
        if (!rr_grantValid && AXI4_rrArbiter_req[k] && (k <= int'(rr_lastGrantId))) begin
            rr_grantValid = 1'b1;
            rr_grantId    = AXI4_SLAVE_ID_W'(k);
        end
    end

    // 3. 译成独热码
    if (rr_grantValid) begin
        rr_grant[rr_grantId] = 1'b1;
    end
end

//------------------------------------------------------------------------------
// 反压锁定与轮询指针更新
//------------------------------------------------------------------------------
always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        rr_grant_r     <= '0;
        rr_grantId_r   <= '0;
        rr_holdFlag_r  <= 1'b0;
        rr_lastGrantId <= AXI4_SLAVE_ID_W'(AXI4_TOTAL_SLAVES - 1);
    end
    else begin
        // 握手成交：解锁 + 更新轮询指针
        if (AXI4_rrArbiter_grantValid && AXI4_rrArbiter_ready) begin
            rr_holdFlag_r  <= 1'b0;
            rr_lastGrantId <= AXI4_rrArbiter_grantId;
        end
        // 下游反压且尚未锁定：锁死本拍获胜者
        else if (AXI4_rrArbiter_grantValid && !AXI4_rrArbiter_ready && !rr_holdFlag_r) begin
            rr_holdFlag_r  <= 1'b1;
            rr_grantId_r   <= rr_grantId;
            rr_grant_r     <= rr_grant;
        end
    end
end

endmodule
