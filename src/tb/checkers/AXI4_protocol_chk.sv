//==============================================================================
// Module  : AXI4_protocol_chk
// Author  : FeelinGood
// Date    : 2026-12-27
// Function: 可复用 AXI4 五通道被动协议探针（纯仿真验证组件，不可综合）
//           - 全端口为 input（仅监听不驱动），可直接挂接在任意 Master / Slave 接口
//           - 检查项：
//               1. 复位期间五通道 VALID 必须全为 0
//               2. 五通道反压（VALID && !READY）期间 VALID 保持为 1 且载荷 $stable
//               3. WLAST 拍数与 AWLEN+1 严格匹配（支持 W 提前于 AW）
//               4. RLAST 拍数与 ARLEN+1 严格匹配（按 ID 队列追踪，支持多 ID 交错）
//               5. 普通访问（AxLOCK==0）绝不返回 EXOKAY，且 B/R ID 必有对应请求
//               6. 可选 4 KB 边界检查（CHECK_4KB=1 开启；错误注入测试可关闭）
//==============================================================================
module AXI4_protocol_chk
    import AXI4_common_pkg::*;
#(
    parameter string NAME      = "AXI4_CHK",    // 探针标签（多口挂载时区分位置）
    parameter bit    CHECK_4KB = 1'b1           // 1: 严查 4 KB 跨界; 0: 允许错误注入测试
) (
    input  logic        clk,
    input  logic        rst_n,

    // AXI4 五通道被动监听口
    input  axi4_aw_t    AXI4_protocolChk_AW,
    input  logic        AXI4_protocolChk_AWVALID,
    input  logic        AXI4_protocolChk_AWREADY,

    input  axi4_w_t     AXI4_protocolChk_W,
    input  logic        AXI4_protocolChk_WVALID,
    input  logic        AXI4_protocolChk_WREADY,

    input  axi4_b_t     AXI4_protocolChk_B,
    input  logic        AXI4_protocolChk_BVALID,
    input  logic        AXI4_protocolChk_BREADY,

    input  axi4_ar_t    AXI4_protocolChk_AR,
    input  logic        AXI4_protocolChk_ARVALID,
    input  logic        AXI4_protocolChk_ARREADY,

    input  axi4_r_t     AXI4_protocolChk_R,
    input  logic        AXI4_protocolChk_RVALID,
    input  logic        AXI4_protocolChk_RREADY,

    // 累计协议违例计数（供 TB 汇总判 PASS / FAIL）
    output int unsigned AXI4_protocolChk_errCnt
);

localparam int NUM_IDS = 1 << AXI4_ID_W;

//------------------------------------------------------------------------------
// 1. SVA 断言：复位期间五通道 VALID 必须全为 0
//------------------------------------------------------------------------------
property p_rst_valid_low;
    @(posedge clk) !rst_n |-> (
        AXI4_protocolChk_AWVALID === 1'b0 &&
        AXI4_protocolChk_WVALID  === 1'b0 &&
        AXI4_protocolChk_BVALID  === 1'b0 &&
        AXI4_protocolChk_ARVALID === 1'b0 &&
        AXI4_protocolChk_RVALID  === 1'b0
    );
endproperty
a_rst_valid_low: assert property (p_rst_valid_low)
    else begin
        $error("[%s][SVA FAIL] VALID must be 0 during reset!", NAME);
        AXI4_protocolChk_errCnt++;
    end

//------------------------------------------------------------------------------
// 2. SVA 断言：五通道反压期间 VALID 保持为 1 且载荷完全稳定
//------------------------------------------------------------------------------
property p_aw_stable;
    @(posedge clk) disable iff (!rst_n)
    (AXI4_protocolChk_AWVALID && !AXI4_protocolChk_AWREADY) |=>
        (AXI4_protocolChk_AWVALID && $stable(AXI4_protocolChk_AW));
endproperty
a_aw_stable: assert property (p_aw_stable)
    else begin
        $error("[%s][SVA FAIL] AW channel unstable during backpressure!", NAME);
        AXI4_protocolChk_errCnt++;
    end

property p_w_stable;
    @(posedge clk) disable iff (!rst_n)
    (AXI4_protocolChk_WVALID && !AXI4_protocolChk_WREADY) |=>
        (AXI4_protocolChk_WVALID && $stable(AXI4_protocolChk_W));
endproperty
a_w_stable: assert property (p_w_stable)
    else begin
        $error("[%s][SVA FAIL] W channel unstable during backpressure!", NAME);
        AXI4_protocolChk_errCnt++;
    end

property p_b_stable;
    @(posedge clk) disable iff (!rst_n)
    (AXI4_protocolChk_BVALID && !AXI4_protocolChk_BREADY) |=>
        (AXI4_protocolChk_BVALID && $stable(AXI4_protocolChk_B));
endproperty
a_b_stable: assert property (p_b_stable)
    else begin
        $error("[%s][SVA FAIL] B channel unstable during backpressure!", NAME);
        AXI4_protocolChk_errCnt++;
    end

property p_ar_stable;
    @(posedge clk) disable iff (!rst_n)
    (AXI4_protocolChk_ARVALID && !AXI4_protocolChk_ARREADY) |=>
        (AXI4_protocolChk_ARVALID && $stable(AXI4_protocolChk_AR));
endproperty
a_ar_stable: assert property (p_ar_stable)
    else begin
        $error("[%s][SVA FAIL] AR channel unstable during backpressure!", NAME);
        AXI4_protocolChk_errCnt++;
    end

property p_r_stable;
    @(posedge clk) disable iff (!rst_n)
    (AXI4_protocolChk_RVALID && !AXI4_protocolChk_RREADY) |=>
        (AXI4_protocolChk_RVALID && $stable(AXI4_protocolChk_R));
endproperty
a_r_stable: assert property (p_r_stable)
    else begin
        $error("[%s][SVA FAIL] R channel unstable during backpressure!", NAME);
        AXI4_protocolChk_errCnt++;
    end

//------------------------------------------------------------------------------
// 3. 事务级队列追踪：WLAST/RLAST 拍数、ID 匹配、EXOKAY 合法性与 4 KB 检查
//------------------------------------------------------------------------------
int unsigned aw_len_q    [$];
int unsigned w_beats_q   [$];
int unsigned w_beat_cnt;

logic        aw_lock_q   [0:NUM_IDS-1][$];
int unsigned ar_len_q    [0:NUM_IDS-1][$];
logic        ar_lock_q   [0:NUM_IDS-1][$];
int unsigned r_beat_cnt  [0:NUM_IDS-1];

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        AXI4_protocolChk_errCnt <= 0;
        aw_len_q.delete();
        w_beats_q.delete();
        w_beat_cnt              <= 0;
        for (int i = 0; i < NUM_IDS; i++) begin
            aw_lock_q[i].delete();
            ar_len_q[i].delete();
            ar_lock_q[i].delete();
            r_beat_cnt[i] <= 0;
        end
    end
    else begin
        // --- AW 握手监听 ---
        if (AXI4_protocolChk_AWVALID && AXI4_protocolChk_AWREADY) begin
            if (CHECK_4KB && axi4_crosses_4kb(AXI4_protocolChk_AW.addr, AXI4_protocolChk_AW.size,
                                              AXI4_protocolChk_AW.len,  AXI4_protocolChk_AW.burst)) begin
                $error("[%s][CHK FAIL] AW crosses 4KB boundary! addr=0x%08h len=%0d size=%0d",
                       NAME, AXI4_protocolChk_AW.addr, AXI4_protocolChk_AW.len, AXI4_protocolChk_AW.size);
                AXI4_protocolChk_errCnt <= AXI4_protocolChk_errCnt + 1;
            end
            aw_len_q.push_back(AXI4_protocolChk_AW.len);
            aw_lock_q[AXI4_protocolChk_AW.id].push_back(AXI4_protocolChk_AW.lock);
        end

        // --- W 握手监听（支持 W 提前于 AW 到达）---
        if (AXI4_protocolChk_WVALID && AXI4_protocolChk_WREADY) begin
            if (AXI4_protocolChk_W.last) begin
                w_beats_q.push_back(w_beat_cnt + 1);
                w_beat_cnt <= 0;
            end
            else begin
                w_beat_cnt <= w_beat_cnt + 1;
            end
        end

        // --- AWLEN 与 WLAST 拍数核对 ---
        if (aw_len_q.size() > 0 && w_beats_q.size() > 0) begin
            int unsigned exp_beats;
            int unsigned got_beats;
            exp_beats = aw_len_q.pop_front() + 1;
            got_beats = w_beats_q.pop_front();
            if (got_beats != exp_beats) begin
                $error("[%s][CHK FAIL] WLAST beat count mismatch! exp=%0d got=%0d",
                       NAME, exp_beats, got_beats);
                AXI4_protocolChk_errCnt <= AXI4_protocolChk_errCnt + 1;
            end
        end

        // --- B 握手监听（ID 存在性 + 非独占写禁回 EXOKAY）---
        if (AXI4_protocolChk_BVALID && AXI4_protocolChk_BREADY) begin
            if (aw_lock_q[AXI4_protocolChk_B.id].size() == 0) begin
                $error("[%s][CHK FAIL] Unexpected B response for BID=0x%0h!",
                       NAME, AXI4_protocolChk_B.id);
                AXI4_protocolChk_errCnt <= AXI4_protocolChk_errCnt + 1;
            end
            else begin
                logic exp_lock;
                exp_lock = aw_lock_q[AXI4_protocolChk_B.id].pop_front();
                if ((axi4_lock_e'(exp_lock) == AXI4_LOCK_NORMAL) &&
                    (axi4_resp_e'(AXI4_protocolChk_B.resp) == AXI4_RESP_EXOKAY)) begin
                    $error("[%s][CHK FAIL] Normal write (AWLOCK=0) returned EXOKAY!", NAME);
                    AXI4_protocolChk_errCnt <= AXI4_protocolChk_errCnt + 1;
                end
            end
        end

        // --- AR 握手监听 ---
        if (AXI4_protocolChk_ARVALID && AXI4_protocolChk_ARREADY) begin
            if (CHECK_4KB && axi4_crosses_4kb(AXI4_protocolChk_AR.addr, AXI4_protocolChk_AR.size,
                                              AXI4_protocolChk_AR.len,  AXI4_protocolChk_AR.burst)) begin
                $error("[%s][CHK FAIL] AR crosses 4KB boundary! addr=0x%08h len=%0d size=%0d",
                       NAME, AXI4_protocolChk_AR.addr, AXI4_protocolChk_AR.len, AXI4_protocolChk_AR.size);
                AXI4_protocolChk_errCnt <= AXI4_protocolChk_errCnt + 1;
            end
            ar_len_q[AXI4_protocolChk_AR.id].push_back(AXI4_protocolChk_AR.len);
            ar_lock_q[AXI4_protocolChk_AR.id].push_back(AXI4_protocolChk_AR.lock);
        end

        // --- R 握手监听（ID 存在性 + RLAST 精确拍数 + 非独占读禁回 EXOKAY）---
        if (AXI4_protocolChk_RVALID && AXI4_protocolChk_RREADY) begin
            if (ar_len_q[AXI4_protocolChk_R.id].size() == 0) begin
                $error("[%s][CHK FAIL] Unexpected R beat for RID=0x%0h!",
                       NAME, AXI4_protocolChk_R.id);
                AXI4_protocolChk_errCnt <= AXI4_protocolChk_errCnt + 1;
            end
            else begin
                int unsigned exp_len;
                logic        exp_lock;
                logic        exp_last;

                exp_len  = ar_len_q[AXI4_protocolChk_R.id][0];
                exp_lock = ar_lock_q[AXI4_protocolChk_R.id][0];
                exp_last = (r_beat_cnt[AXI4_protocolChk_R.id] == exp_len);

                if ((axi4_lock_e'(exp_lock) == AXI4_LOCK_NORMAL) &&
                    (axi4_resp_e'(AXI4_protocolChk_R.resp) == AXI4_RESP_EXOKAY)) begin
                    $error("[%s][CHK FAIL] Normal read (ARLOCK=0) returned EXOKAY!", NAME);
                    AXI4_protocolChk_errCnt <= AXI4_protocolChk_errCnt + 1;
                end

                if (AXI4_protocolChk_R.last !== exp_last) begin
                    $error("[%s][CHK FAIL] RLAST mismatch for RID=0x%0h beat=%0d exp_last=%0b got=%0b!",
                           NAME, AXI4_protocolChk_R.id, r_beat_cnt[AXI4_protocolChk_R.id],
                           exp_last, AXI4_protocolChk_R.last);
                    AXI4_protocolChk_errCnt <= AXI4_protocolChk_errCnt + 1;
                end

                if (AXI4_protocolChk_R.last) begin
                    void'(ar_len_q[AXI4_protocolChk_R.id].pop_front());
                    void'(ar_lock_q[AXI4_protocolChk_R.id].pop_front());
                    r_beat_cnt[AXI4_protocolChk_R.id] <= 0;
                end
                else begin
                    r_beat_cnt[AXI4_protocolChk_R.id] <= r_beat_cnt[AXI4_protocolChk_R.id] + 1;
                end
            end
        end
    end
end

endmodule
