`timescale 1ns/1ps

//==============================================================================
// Module  : AXI4_qosArbiter_tb
// Author  : FeelinGood
// Date    : 2026-12-28
// Function: AXI4_qosArbiter 自动化验证平台
//           - SVA 断言：独热性、grantValid 与 req 一致、反压期间 grant/grantId 严格稳定
//           - Case 1：单路请求与空载
//           - Case 2：不同 AxQOS 优先级抢占（高 QoS 胜出）
//           - Case 3：同 AxQOS 严格 Round-Robin 轮询（M0 <-> M1 交替）
//           - Case 4：老化防饿死（低 QoS 连续等满 AXI4_QOS_AGE_MAX 拍强制反超）
//           - Case 5：下游 ready=0 反压锁定（期间新来更高 QoS 绝不中途换人）
//           - Case 6：随机压力测试（随机 req / qos / ready 200 拍，SVA 全程盯死）
//==============================================================================
module AXI4_qosArbiter_tb
    import AXI4_crossbar_pkg::*;
;

logic                              clk;
logic                              rst_n;

logic [AXI4_NUM_MASTERS-1:0]       AXI4_qosArbiter_req;
logic [AXI4_NUM_MASTERS-1:0][3:0]  AXI4_qosArbiter_qos;
logic                              AXI4_qosArbiter_ready;

logic                              AXI4_qosArbiter_grantValid;
logic [AXI4_NUM_MASTERS-1:0]       AXI4_qosArbiter_grant;
logic [AXI4_MASTER_ID_W-1:0]       AXI4_qosArbiter_grantId;

int unsigned                       err_cnt;

initial clk = 1'b0;
always #5 clk = ~clk;

//------------------------------------------------------------------------------
// 例化待测模块 DUT
//------------------------------------------------------------------------------
AXI4_qosArbiter u_dut (
    .clk                        (clk),
    .rst_n                      (rst_n),
    .AXI4_qosArbiter_req        (AXI4_qosArbiter_req),
    .AXI4_qosArbiter_qos        (AXI4_qosArbiter_qos),
    .AXI4_qosArbiter_ready      (AXI4_qosArbiter_ready),
    .AXI4_qosArbiter_grantValid (AXI4_qosArbiter_grantValid),
    .AXI4_qosArbiter_grant      (AXI4_qosArbiter_grant),
    .AXI4_qosArbiter_grantId    (AXI4_qosArbiter_grantId)
);

//------------------------------------------------------------------------------
// SVA 协议断言
//------------------------------------------------------------------------------
// 1. 独热性：grantValid=1 时 grant 严格独热，grantValid=0 时 grant 全 0
property p_grant_onehot;
    @(posedge clk) disable iff (!rst_n)
    AXI4_qosArbiter_grantValid ? $onehot(AXI4_qosArbiter_grant) : (AXI4_qosArbiter_grant === '0);
endproperty
a_grant_onehot: assert property (p_grant_onehot)
    else begin
        $error("[SVA FAIL] grant not one-hot! valid=%0b grant=%0b",
               AXI4_qosArbiter_grantValid, AXI4_qosArbiter_grant);
        err_cnt++;
    end

// 2. 编号一致性：grantValid=1 时 grant[grantId] 必须为 1
property p_grant_id_match;
    @(posedge clk) disable iff (!rst_n)
    AXI4_qosArbiter_grantValid |-> AXI4_qosArbiter_grant[AXI4_qosArbiter_grantId];
endproperty
a_grant_id_match: assert property (p_grant_id_match)
    else begin
        $error("[SVA FAIL] grantId=%0d mismatches grant=%0b!",
               AXI4_qosArbiter_grantId, AXI4_qosArbiter_grant);
        err_cnt++;
    end

// 3. 反压锁定铁律：grantValid=1 && ready=0 时，下一拍 grantValid / grant / grantId 绝不许变！
property p_grant_hold_on_backpressure;
    @(posedge clk) disable iff (!rst_n)
    (AXI4_qosArbiter_grantValid && !AXI4_qosArbiter_ready) |=>
        (AXI4_qosArbiter_grantValid &&
         $stable(AXI4_qosArbiter_grant) &&
         $stable(AXI4_qosArbiter_grantId));
endproperty
a_grant_hold_on_backpressure: assert property (p_grant_hold_on_backpressure)
    else begin
        $error("[SVA FAIL] Grant changed during backpressure (ready=0)!");
        err_cnt++;
    end

//------------------------------------------------------------------------------
// 辅助检查任务
//------------------------------------------------------------------------------
task automatic expect_grant(
    input bit                          exp_valid,
    input logic [AXI4_MASTER_ID_W-1:0] exp_id,
    input string                       tag
);
    #1; // 等待本拍组合逻辑稳定
    if (AXI4_qosArbiter_grantValid !== exp_valid) begin
        $error("[FAIL][%s] grantValid mismatch! exp=%0b got=%0b",
               tag, exp_valid, AXI4_qosArbiter_grantValid);
        err_cnt++;
    end
    else if (exp_valid && (AXI4_qosArbiter_grantId !== exp_id)) begin
        $error("[FAIL][%s] grantId mismatch! exp=%0d got=%0d (grant=%0b)",
               tag, exp_id, AXI4_qosArbiter_grantId, AXI4_qosArbiter_grant);
        err_cnt++;
    end
endtask

//------------------------------------------------------------------------------
// 主测试流程
//------------------------------------------------------------------------------
initial begin
    rst_n                 = 1'b0;
    AXI4_qosArbiter_req   = '0;
    AXI4_qosArbiter_qos   = '0;
    AXI4_qosArbiter_ready = 1'b1;
    err_cnt               = 0;

    repeat (3) @(posedge clk);
    rst_n = 1'b1;
    @(posedge clk);

    // Case 1: 空载 & 单路请求（哪怕空闲路残留高 QoS=15 也绝不干扰！）
    $display("--- Case 1: Idle & single requester ---");
    AXI4_qosArbiter_req <= 2'b00;
    AXI4_qosArbiter_qos <= {4'd15, 4'd15};
    @(posedge clk);
    expect_grant(1'b0, 1'd0, "C1_idle");

    AXI4_qosArbiter_req <= 2'b01; // 仅 M0 请求（QoS=0），M1 空闲但残留 QoS=15
    AXI4_qosArbiter_qos <= {4'd15, 4'd0};
    @(posedge clk);
    expect_grant(1'b1, 1'd0, "C1_only_M0_qos0");

    AXI4_qosArbiter_req <= 2'b10; // 仅 M1 请求（QoS=0），M0 空闲但残留 QoS=15
    AXI4_qosArbiter_qos <= {4'd0, 4'd15};
    @(posedge clk);
    expect_grant(1'b1, 1'd1, "C1_only_M1_qos0");

    // Case 2: 不同 QoS 优先级竞争（高 QoS 胜出）
    $display("--- Case 2: Higher AxQOS wins ---");
    AXI4_qosArbiter_req <= 2'b11;
    AXI4_qosArbiter_qos <= {4'd12, 4'd2}; // M1=12 > M0=2
    @(posedge clk);
    expect_grant(1'b1, 1'd1, "C2_M1_higher");

    AXI4_qosArbiter_qos <= {4'd3, 4'd10}; // M0=10 > M1=3
    @(posedge clk);
    expect_grant(1'b1, 1'd0, "C2_M0_higher");

    // Case 3: 相同 QoS 严格轮询（M0 <-> M1 交替 6 拍）
    $display("--- Case 3: Equal QoS Round-Robin fairness ---");
    AXI4_qosArbiter_req <= 2'b00;
    @(posedge clk); // 清一拍等计数归零
    AXI4_qosArbiter_req <= 2'b11;
    AXI4_qosArbiter_qos <= {4'd5, 4'd5};
    begin
        logic [AXI4_MASTER_ID_W-1:0] first_id;
        @(posedge clk);
        #1;
        first_id = AXI4_qosArbiter_grantId;
        for (int cyc = 1; cyc < 6; cyc++) begin
            @(posedge clk);
            expect_grant(1'b1, first_id ^ AXI4_MASTER_ID_W'(cyc[0]), "C3_RR_alternate");
        end
    end

    // Case 4: 老化防饿死（M1 持续 QoS=12，M0 持续 QoS=2，等待满 AXI4_QOS_AGE_MAX 拍后 M0 必反超！）
    $display("--- Case 4: Aging starvation rescue (AGE_MAX=%0d) ---", AXI4_QOS_AGE_MAX);
    AXI4_qosArbiter_req <= 2'b00;
    @(posedge clk); // 清零两路 wait_cnt
    AXI4_qosArbiter_req   <= 2'b11;
    AXI4_qosArbiter_qos   <= {4'd12, 4'd2};
    AXI4_qosArbiter_ready <= 1'b1;

    begin
        int m0_wins;
        m0_wins = 0;
        for (int cyc = 0; cyc < (AXI4_QOS_AGE_MAX + 3); cyc++) begin
            @(posedge clk);
            #1;
            if (AXI4_qosArbiter_grantValid && AXI4_qosArbiter_grantId == 1'd0) begin
                m0_wins++;
            end
        end
        if (m0_wins == 0) begin
            $error("[FAIL][C4_aging] Low-QoS M0 starved! 0 wins in %0d cycles!", AXI4_QOS_AGE_MAX + 3);
            err_cnt++;
        end
        else begin
            $display("    -> M0 rescued by aging (%0d win in %0d cycles)", m0_wins, AXI4_QOS_AGE_MAX + 3);
        end
    end

    // Case 5: 反压锁定（M0 以低 QoS=1 拿到授权但 ready=0；下拍 M1 带着 QoS=15 闯入，必须死锁保持 M0！）
    $display("--- Case 5: Backpressure grant hold ---");
    AXI4_qosArbiter_req   <= 2'b00;
    AXI4_qosArbiter_ready <= 1'b1;
    @(posedge clk);

    // 拍 1: 仅 M0 请求（QoS=1），下游反压 ready=0 -> M0 获胜并进入锁定态
    AXI4_qosArbiter_req   <= 2'b01;
    AXI4_qosArbiter_qos   <= {4'd15, 4'd1};
    AXI4_qosArbiter_ready <= 1'b0;
    @(posedge clk);
    expect_grant(1'b1, 1'd0, "C5_M0_locked_start");

    // 拍 2~4: M1 带着最高 QoS=15 闯入，ready 仍为 0 -> 必须死锁保持 M0 不换人！
    AXI4_qosArbiter_req <= 2'b11;
    for (int cyc = 0; cyc < 3; cyc++) begin
        @(posedge clk);
        expect_grant(1'b1, 1'd0, "C5_M0_held_against_M1");
    end

    // 拍 5: 下游恢复 ready=1 -> 本拍上升沿前 M0 仍被锁定并准备成交，上升沿成交后立刻解锁、下拍零气泡切换给 M1！
    AXI4_qosArbiter_ready <= 1'b1;
    expect_grant(1'b1, 1'd0, "C5_M0_before_handshake_edge");
    @(posedge clk);
    expect_grant(1'b1, 1'd1, "C5_M1_wins_immediately_after_unlock");

    // Case 6: 200 拍随机压力测试（遵守 AXI 规则：被授权但未握手的 Master 保持 req 稳定）
    $display("--- Case 6: Random stress (200 cycles) ---");
    begin
        logic [AXI4_NUM_MASTERS-1:0]      next_req;
        logic [AXI4_NUM_MASTERS-1:0][3:0] next_qos;
        next_req = '0;
        next_qos = '0;
        for (int cyc = 0; cyc < 200; cyc++) begin
            for (int m = 0; m < AXI4_NUM_MASTERS; m++) begin
                // AXI 主机铁律：若本路已发 req 但未被成交，保持 req 和 qos 不变
                if (AXI4_qosArbiter_req[m] && !(AXI4_qosArbiter_grant[m] && AXI4_qosArbiter_ready)) begin
                    next_req[m] = AXI4_qosArbiter_req[m];
                    next_qos[m] = AXI4_qosArbiter_qos[m];
                end
                else begin
                    next_req[m] = 1'($urandom_range(0, 1));
                    next_qos[m] = 4'($urandom_range(0, 15));
                end
            end
            AXI4_qosArbiter_req   <= next_req;
            AXI4_qosArbiter_qos   <= next_qos;
            AXI4_qosArbiter_ready <= 1'($urandom_range(0, 1));
            @(posedge clk);
        end
    end

    AXI4_qosArbiter_req   <= '0;
    AXI4_qosArbiter_ready <= 1'b1;
    repeat (3) @(posedge clk);

    $display("=============================================");
    $display("ERRORS=%0d", err_cnt);
    if (err_cnt == 0) begin
        $display("RESULT: PASS");
    end
    else begin
        $display("RESULT: FAIL");
    end
    $display("=============================================");
    $finish;
end

endmodule
