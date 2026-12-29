//==============================================================================
// Module  : AXI4_qosArbiter
// Author  : FeelinGood & Gemini4 neon
// Date    : 2026-12-28
// Function: AXI4 多主机仲裁器（AxQOS 优先级 + Round-Robin 轮询 + 老化防饿死 + 反压锁定）
//           - 有效优先级为 5-bit {urgent, qos}，等满 AXI4_QOS_AGE_MAX 拍强制提权防饿死
//           - 同优先级按 rr_ptr 轮询保证公平性
//           - 下游 ready==0 反压时自动锁定当前获胜者直至握手完成，严格满足 AXI 稳定铁律
//==============================================================================
module AXI4_qosArbiter
    import AXI4_crossbar_pkg::*;
(
    input  logic                              clk,
    input  logic                              rst_n,

    // 各主机请求与 4-bit AxQOS 优先级
    input  logic [AXI4_NUM_MASTERS-1:0]       AXI4_qosArbiter_req,
    input  logic [AXI4_NUM_MASTERS-1:0][3:0]  AXI4_qosArbiter_qos,

    // 下游握手就绪信号（直连从机的 AWREADY / ARREADY / BREADY / RREADY）
    input  logic                              AXI4_qosArbiter_ready,

    // 仲裁输出
    output logic                              AXI4_qosArbiter_grantValid, // 1 = 有合法获胜者
    output logic [AXI4_NUM_MASTERS-1:0]       AXI4_qosArbiter_grant,      // 独热码授权（最多 1 位为 1）
    output logic [AXI4_MASTER_ID_W-1:0]       AXI4_qosArbiter_grantId     // 获胜者二进制编号（驱动 MUX）
);

//------------------------------------------------------------------------------
// 组合条件
//------------------------------------------------------------------------------
logic [AXI4_NUM_MASTERS-1:0][AXI4_NUM_MASTERS-1:0]  Qos_compMatrix;
logic [AXI4_NUM_MASTERS-1:0]                        Qos_Max;

logic [AXI4_NUM_MASTERS-1:0]                        Qos_grant;
logic [AXI4_MASTER_ID_W-1:0]                        Qos_grantID;
logic [AXI4_MASTER_ID_W-1:0]                        Qos_lastGrantID;
logic                                               Qos_grantValid;

logic [AXI4_NUM_MASTERS-1:0]                        Qos_grant_r;
logic [AXI4_MASTER_ID_W-1:0]                        Qos_grantID_r;
logic                                               Qos_grant_holdFlag_r;

logic [AXI4_NUM_MASTERS-1:0][AXI4_QOS_AGE_W-1:0]    wait_cnt_r;  // 每路已经白等了多少拍
logic [AXI4_NUM_MASTERS-1:0]                        urgent;      // 1 = 等满上限，触发加急

//------------------------------------------------------------------------------
// 输出连线
//------------------------------------------------------------------------------
// 出口 MUX：锁定期间死锁旧赢家，否则输出本拍新结果
assign  AXI4_qosArbiter_grantValid  = Qos_grant_holdFlag_r ? 1'b1          : Qos_grantValid;
assign  AXI4_qosArbiter_grant       = Qos_grant_holdFlag_r ? Qos_grant_r   : Qos_grant;
assign  AXI4_qosArbiter_grantId     = Qos_grant_holdFlag_r ? Qos_grantID_r : Qos_grantID;

//------------------------------------------------------------------------------
// Qos信号转换
//------------------------------------------------------------------------------
// 对每个 Qos 和其它路的 Qos 进行比较 得到比较矩阵
always_comb begin
    integer i;
    integer j;
    for (i = 0; i < AXI4_NUM_MASTERS; i++) begin
        for (j = 0; j < AXI4_NUM_MASTERS; j++) begin
            // 注意为了后面计算 Qos_Max 只要不小于的情况都记为 1
            Qos_compMatrix[i][j] = ((i == j) || (!AXI4_qosArbiter_req[j]) || ({urgent[i], AXI4_qosArbiter_qos[i]} >= {urgent[j], AXI4_qosArbiter_qos[j]})) ? 1'b1 : 1'b0;
        end
        // 得到每个 Qos 比较的结果 含1则为最大
        Qos_Max[i] = AXI4_qosArbiter_req[i] && (&Qos_compMatrix[i]);
    end
end

// 从 Qos_Max 中按 Qos_lastGrantID 顺时针选出赢家（先低段兜底，再高段覆盖）
always_comb begin
    integer k;
    Qos_grant      = '0;
    Qos_grantID    = '0;
    Qos_grantValid = 1'b0;
    
    // 1. 先从 last_win 往上 (++) 找第一个是 1 的
    for (k = 0; k < AXI4_NUM_MASTERS; k++) begin
        if (!Qos_grantValid && Qos_Max[k] && (k > int'(Qos_lastGrantID))) begin
            Qos_grantValid = 1'b1;
            Qos_grantID    = AXI4_MASTER_ID_W'(k);
        end
    end

    // 2. 如果上面没找到 (!comb_grantValid)，回到 0 往上 (++) 找第一个是 1 的
    for (k = 0; k < AXI4_NUM_MASTERS; k++) begin
        if (!Qos_grantValid && Qos_Max[k] && (k <= int'(Qos_lastGrantID))) begin
            Qos_grantValid = 1'b1;
            Qos_grantID    = AXI4_MASTER_ID_W'(k);
        end
    end

    // 3. 译成独热码
    if (Qos_grantValid) begin
        Qos_grant[Qos_grantID] = 1'b1;
    end
end

// 对选中的 ID 挂起服务
always_ff @( posedge clk or negedge rst_n ) begin
    if (!rst_n) begin
        Qos_grant_r             <=  '0;
        Qos_grantID_r           <=  '0;
        Qos_grant_holdFlag_r    <= 1'b0;
        Qos_lastGrantID         <= AXI4_MASTER_ID_W'(AXI4_NUM_MASTERS - 1);
    end
    else begin
        // 下游空闲 + 本地有效 = 记录本次成功的 ID
        if (AXI4_qosArbiter_grantValid && AXI4_qosArbiter_ready) begin
            Qos_grant_holdFlag_r<= 1'b0;
            Qos_lastGrantID     <= AXI4_qosArbiter_grantId;
        end
        // 下游阻塞 + 尚未锁定 = 锁定一次
        else if (AXI4_qosArbiter_grantValid && !AXI4_qosArbiter_ready && !Qos_grant_holdFlag_r) begin
            Qos_grant_holdFlag_r<= 1'b1;
            Qos_grantID_r       <= Qos_grantID;
            Qos_grant_r         <= Qos_grant;
        end
    end
end

//------------------------------------------------------------------------------
// 老化计时系统 + 紧急标志生成
//------------------------------------------------------------------------------
// aging 计数
always_ff @( posedge clk or negedge rst_n ) begin
    if (!rst_n) begin
        wait_cnt_r  <= '0;
    end
    else begin
        for (int m = 0; m < AXI4_NUM_MASTERS; m++) begin
            // 主动取消请求 或 握手成交 = 计数清零
            if (!AXI4_qosArbiter_req[m] || (AXI4_qosArbiter_grant[m] && AXI4_qosArbiter_ready)) begin
                wait_cnt_r[m] <= '0;
            end
            // 有请求 且 一直没被选中 + 没有到最大计数值 = 计数 + 1
            else if ((AXI4_qosArbiter_req[m] && !AXI4_qosArbiter_grant[m]) && (wait_cnt_r[m] < AXI4_QOS_AGE_W'(AXI4_QOS_AGE_MAX))) begin
                wait_cnt_r[m] <= wait_cnt_r[m] + 1'b1;
            end
            // 其它情况 计数保持不变
            else begin
                wait_cnt_r[m] <= wait_cnt_r[m];
            end
        end
    end
end

// urgent 标志生成
always_comb begin
    for (int n = 0; n < AXI4_NUM_MASTERS; n++) begin
        urgent[n] = (wait_cnt_r[n] >= AXI4_QOS_AGE_W'(AXI4_QOS_AGE_MAX));
    end
end

endmodule
