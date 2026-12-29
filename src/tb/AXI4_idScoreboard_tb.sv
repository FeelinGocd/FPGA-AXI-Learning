`timescale 1ns/1ps

//==============================================================================
// Module  : AXI4_idScoreboard_tb
// Author  : FeelinGood
// Date    : 2026-12-29
// Function: AXI4_idScoreboard 自动化验证平台
//           - Case 1: 同 ID 连续访问同一外设（放行）-> 跨外设访问（拦截）-> 回完后自动放行
//           - Case 2: 不同 ID 并发访问不同外设（互不干扰，全部放行）
//           - Case 3: 同 ID 达到 AXI4_MAX_OUTSTANDING=15 上限后自动拦截防溢出
//           - Case 4: 同拍并发 issue + resp（同 ID 抵消 & 不同 ID 各自加减）
//           - Case 5: 200 拍随机并发发单/销账，与参考记分牌逐拍精确比对
//==============================================================================
module AXI4_idScoreboard_tb
    import AXI4_common_pkg::*,
           AXI4_crossbar_pkg::*;
;

logic                       clk;
logic                       rst_n;

logic [AXI4_ID_W-1:0]       AXI4_idScoreboard_AxID;
logic [AXI4_SLAVE_ID_W-1:0] AXI4_idScoreboard_slaveId;
logic                       AXI4_idScoreboard_allow;
logic                       AXI4_idScoreboard_AxTrig;

logic                       AXI4_idScoreboard_respTrig;
logic [AXI4_ID_W-1:0]       AXI4_idScoreboard_respID;

// 金标准参考模型
int unsigned                ref_cnt   [0:AXI4_NUM_IDS-1];
int unsigned                ref_slave [0:AXI4_NUM_IDS-1];
int unsigned                err_cnt;

initial clk = 1'b0;
always #5 clk = ~clk;

//------------------------------------------------------------------------------
// 例化待测模块 DUT
//------------------------------------------------------------------------------
AXI4_idScoreboard u_dut (
    .clk                        (clk),
    .rst_n                      (rst_n),
    .AXI4_idScoreboard_AxID     (AXI4_idScoreboard_AxID),
    .AXI4_idScoreboard_slaveId  (AXI4_idScoreboard_slaveId),
    .AXI4_idScoreboard_allow    (AXI4_idScoreboard_allow),
    .AXI4_idScoreboard_AxTrig   (AXI4_idScoreboard_AxTrig),
    .AXI4_idScoreboard_respTrig (AXI4_idScoreboard_respTrig),
    .AXI4_idScoreboard_respID   (AXI4_idScoreboard_respID)
);

//------------------------------------------------------------------------------
// 辅助任务：检查 allow 输出是否符合预期
//------------------------------------------------------------------------------
task automatic check_allow(
    input logic [AXI4_ID_W-1:0]       axid,
    input logic [AXI4_SLAVE_ID_W-1:0] sid,
    input bit                         exp_allow,
    input string                      tag
);
    AXI4_idScoreboard_AxID    = axid;
    AXI4_idScoreboard_slaveId = sid;
    #1;
    if (AXI4_idScoreboard_allow !== exp_allow) begin
        $error("[FAIL][%s] AxID=%0d slaveId=%0d allow mismatch! exp=%0b got=%0b",
               tag, axid, sid, exp_allow, AXI4_idScoreboard_allow);
        err_cnt++;
    end
endtask

// 辅助任务：单拍执行发单 / 回单（可同拍并发）并同步更新参考模型
task automatic step_txn(
    input bit                         do_issue,
    input logic [AXI4_ID_W-1:0]       axid,
    input logic [AXI4_SLAVE_ID_W-1:0] sid,
    input bit                         do_resp,
    input logic [AXI4_ID_W-1:0]       rid
);
    AXI4_idScoreboard_AxID     <= axid;
    AXI4_idScoreboard_slaveId  <= sid;
    AXI4_idScoreboard_AxTrig   <= do_issue;
    AXI4_idScoreboard_respTrig <= do_resp;
    AXI4_idScoreboard_respID   <= rid;
    @(posedge clk);
    if (do_issue) begin
        ref_cnt[axid]++;
        ref_slave[axid] = int'(sid);
    end
    if (do_resp) begin
        ref_cnt[rid]--;
    end
    AXI4_idScoreboard_AxTrig   <= 1'b0;
    AXI4_idScoreboard_respTrig <= 1'b0;
endtask

//------------------------------------------------------------------------------
// 主测试流程
//------------------------------------------------------------------------------
initial begin
    rst_n                      = 1'b0;
    AXI4_idScoreboard_AxID     = '0;
    AXI4_idScoreboard_slaveId  = '0;
    AXI4_idScoreboard_AxTrig   = 1'b0;
    AXI4_idScoreboard_respTrig = 1'b0;
    AXI4_idScoreboard_respID   = '0;
    err_cnt                    = 0;
    for (int i = 0; i < AXI4_NUM_IDS; i++) begin
        ref_cnt[i]   = 0;
        ref_slave[i] = 0;
    end

    repeat (3) @(posedge clk);
    rst_n = 1'b1;
    @(posedge clk);

    // Case 1: 同 ID 连续访问同一外设 -> 跨外设拦截 -> 全部回完后解锁
    $display("--- Case 1: Same-ID cross-slave blocking & release ---");
    check_allow(4'd3, 2'd1, 1'b1, "C1_empty_allow");
    step_txn(1'b1, 4'd3, 2'd1, 1'b0, 4'd0); // ID=3 -> Slave 1 (cnt=1)
    check_allow(4'd3, 2'd1, 1'b1, "C1_same_slave_allow");
    check_allow(4'd3, 2'd0, 1'b0, "C1_diff_slave_block");
    check_allow(4'd3, 2'd2, 1'b0, "C1_default_slave_block");

    step_txn(1'b1, 4'd3, 2'd1, 1'b0, 4'd0); // ID=3 -> Slave 1 (cnt=2)
    step_txn(1'b0, 4'd0, 2'd0, 1'b1, 4'd3); // 回完第 1 笔 (cnt=1)
    check_allow(4'd3, 2'd0, 1'b0, "C1_still_1_pending_block");

    step_txn(1'b0, 4'd0, 2'd0, 1'b1, 4'd3); // 回完第 2 笔 (cnt=0)
    check_allow(4'd3, 2'd0, 1'b1, "C1_all_done_switch_slave_allow");

    // Case 2: 不同 ID 并发访问不同外设（互不干扰）
    $display("--- Case 2: Different IDs to different slaves concurrently ---");
    step_txn(1'b1, 4'd1, 2'd0, 1'b0, 4'd0); // ID=1 -> Slave 0
    step_txn(1'b1, 4'd5, 2'd1, 1'b0, 4'd0); // ID=5 -> Slave 1
    check_allow(4'd1, 2'd1, 1'b0, "C2_id1_blocked_for_s1");
    check_allow(4'd5, 2'd0, 1'b0, "C2_id5_blocked_for_s0");
    check_allow(4'd7, 2'd2, 1'b1, "C2_id7_free_for_s2");
    step_txn(1'b0, 4'd0, 2'd0, 1'b1, 4'd1);
    step_txn(1'b0, 4'd0, 2'd0, 1'b1, 4'd5);

    // Case 3: 同 ID 达到 AXI4_MAX_OUTSTANDING=15 上限后拦截防溢出
    $display("--- Case 3: Max outstanding saturation (%0d) ---", AXI4_MAX_OUTSTANDING);
    for (int k = 0; k < AXI4_MAX_OUTSTANDING; k++) begin
        check_allow(4'd9, 2'd0, 1'b1, "C3_under_max_allow");
        step_txn(1'b1, 4'd9, 2'd0, 1'b0, 4'd0);
    end
    check_allow(4'd9, 2'd0, 1'b0, "C3_at_max_block");
    step_txn(1'b0, 4'd0, 2'd0, 1'b1, 4'd9); // 退 1 笔 -> cnt=14
    check_allow(4'd9, 2'd0, 1'b1, "C3_below_max_allow");

    // Case 4: 同拍既发又回（同 ID 抵消 & 不同 ID 各算各的）
    $display("--- Case 4: Simultaneous issue & resp (same ID & diff ID) ---");
    // 4.1 同 ID=9：cnt=14 时同拍 +1 且 -1 -> 保持 14，仍未满
    step_txn(1'b1, 4'd9, 2'd0, 1'b1, 4'd9);
    check_allow(4'd9, 2'd0, 1'b1, "C4_same_id_cancel_still_14");
    check_allow(4'd9, 2'd1, 1'b0, "C4_same_id_still_locked_s0");
    // 4.2 不同 ID：ID=2 发单(+1 -> 1)，ID=9 回单(-1 -> 13)
    step_txn(1'b1, 4'd2, 2'd1, 1'b1, 4'd9);
    check_allow(4'd2, 2'd0, 1'b0, "C4_diff_id_id2_locked_s1");
    check_allow(4'd2, 2'd1, 1'b1, "C4_diff_id_id2_allow_s1");

    // 清空 Case 3/4 残留计数
    step_txn(1'b0, 4'd0, 2'd0, 1'b1, 4'd2);
    for (int k = 0; k < 13; k++) begin
        step_txn(1'b0, 4'd0, 2'd0, 1'b1, 4'd9);
    end

    // Case 5: 200 拍随机并发发单/销账，与参考模型逐拍精确比对
    $display("--- Case 5: Random 200-cycle scoreboard stress ---");
    for (int cyc = 0; cyc < 200; cyc++) begin
        logic [AXI4_ID_W-1:0]       rand_axid;
        logic [AXI4_SLAVE_ID_W-1:0] rand_sid;
        logic [AXI4_ID_W-1:0]       rand_rid;
        bit                         exp_allow;
        bit                         do_issue;
        bit                         do_resp;

        rand_axid = AXI4_ID_W'($urandom_range(0, AXI4_NUM_IDS - 1));
        rand_sid  = AXI4_SLAVE_ID_W'($urandom_range(0, AXI4_NUM_SLAVES));
        exp_allow = (ref_cnt[rand_axid] == 0) ||
                    ((ref_slave[rand_axid] == int'(rand_sid)) &&
                     (ref_cnt[rand_axid] < AXI4_MAX_OUTSTANDING));

        check_allow(rand_axid, rand_sid, exp_allow, "C5_rand");

        // 随机选一个有在途事务的 ID 做销账
        do_resp  = 1'b0;
        rand_rid = '0;
        if ($urandom_range(0, 1)) begin
            for (int tries = 0; tries < 4; tries++) begin
                int cand;
                cand = $urandom_range(0, AXI4_NUM_IDS - 1);
                if (ref_cnt[cand] > 0) begin
                    do_resp  = 1'b1;
                    rand_rid = AXI4_ID_W'(cand);
                    break;
                end
            end
        end

        do_issue = exp_allow && ($urandom_range(0, 1) == 1);
        step_txn(do_issue, rand_axid, rand_sid, do_resp, rand_rid);
    end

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
