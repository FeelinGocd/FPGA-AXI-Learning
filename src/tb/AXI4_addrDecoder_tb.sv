`timescale 1ns/1ps

//==============================================================================
// Module  : AXI4_addrDecoder_tb
// Author  : FeelinGood
// Date    : 2026-12-28
// Function: AXI4_addrDecoder 自动化验证平台（边界精确检查 + 独热校验 + 随机压测）
//==============================================================================
module AXI4_addrDecoder_tb
    import AXI4_common_pkg::*,
           AXI4_crossbar_pkg::*;
;

logic [AXI4_ADDR_W-1:0]     AXI4_addrDecoder_addr;
logic [AXI4_SLAVE_ID_W-1:0] AXI4_addrDecoder_slaveId;
logic [AXI4_NUM_SLAVES:0]   AXI4_addrDecoder_slaveSelect;
logic [3:0]                 AXI4_addrDecoder_region;
logic                       AXI4_addrDecoder_decodeError;

int unsigned                test_cnt;
int unsigned                err_cnt;

//------------------------------------------------------------------------------
// 例化待测模块 DUT
//------------------------------------------------------------------------------
AXI4_addrDecoder u_dut (
    .AXI4_addrDecoder_addr        (AXI4_addrDecoder_addr),
    .AXI4_addrDecoder_slaveId     (AXI4_addrDecoder_slaveId),
    .AXI4_addrDecoder_slaveSelect (AXI4_addrDecoder_slaveSelect),
    .AXI4_addrDecoder_region      (AXI4_addrDecoder_region),
    .AXI4_addrDecoder_decodeError (AXI4_addrDecoder_decodeError)
);

//------------------------------------------------------------------------------
// 辅助任务：激励 1 个地址，并与参考规则表模型逐口核对（含严格独热检查）
//------------------------------------------------------------------------------
task automatic check_addr(input logic [AXI4_ADDR_W-1:0] addr);
    logic [AXI4_SLAVE_ID_W-1:0] exp_slaveId;
    logic [AXI4_NUM_SLAVES:0]   exp_slaveSelect;
    logic [3:0]                 exp_region;
    logic                       exp_decodeError;

    // 1. 激励并等待组合逻辑稳定
    AXI4_addrDecoder_addr = addr;
    #1;

    // 2. 计算期望值（Rule 0 优先级最高，未命中走 Default Slave）
    exp_slaveId     = AXI4_SLAVE_ID_W'(AXI4_DEFAULT_SLAVE_ID);
    exp_region      = 4'd0;
    exp_decodeError = 1'b1;
    for (int i = AXI4_NUM_RULES - 1; i >= 0; i--) begin
        if ((addr >= AXI4_ADDR_MAP[i].start_addr) && (addr <= AXI4_ADDR_MAP[i].end_addr)) begin
            exp_slaveId     = AXI4_ADDR_MAP[i].slave_id;
            exp_region      = AXI4_ADDR_MAP[i].region;
            exp_decodeError = 1'b0;
        end
    end
    exp_slaveSelect              = '0;
    exp_slaveSelect[exp_slaveId] = 1'b1;

    // 3. 逐口校验 + 严格独热检查
    if (!$onehot(AXI4_addrDecoder_slaveSelect)) begin
        $error("[FAIL] addr=0x%08h slaveSelect not one-hot! got=%0b", addr, AXI4_addrDecoder_slaveSelect);
        err_cnt++;
    end
    if (AXI4_addrDecoder_slaveId !== exp_slaveId) begin
        $error("[FAIL] addr=0x%08h slaveId mismatch! exp=%0d got=%0d",
               addr, exp_slaveId, AXI4_addrDecoder_slaveId);
        err_cnt++;
    end
    if (AXI4_addrDecoder_slaveSelect !== exp_slaveSelect) begin
        $error("[FAIL] addr=0x%08h slaveSelect mismatch! exp=%0b got=%0b",
               addr, exp_slaveSelect, AXI4_addrDecoder_slaveSelect);
        err_cnt++;
    end
    if (AXI4_addrDecoder_region !== exp_region) begin
        $error("[FAIL] addr=0x%08h region mismatch! exp=%0d got=%0d",
               addr, exp_region, AXI4_addrDecoder_region);
        err_cnt++;
    end
    if (AXI4_addrDecoder_decodeError !== exp_decodeError) begin
        $error("[FAIL] addr=0x%08h decodeError mismatch! exp=%0b got=%0b",
               addr, exp_decodeError, AXI4_addrDecoder_decodeError);
        err_cnt++;
    end
    test_cnt++;
endtask

//------------------------------------------------------------------------------
// 主测试流程
//------------------------------------------------------------------------------
initial begin
    AXI4_addrDecoder_addr = '0;
    test_cnt              = 0;
    err_cnt               = 0;

    // Case 1: 遍历每条规则的精确边界（start / mid / end 以及相邻越界 start-1 / end+1）
    $display("--- Case 1: Directed boundary checks for all %0d rules ---", AXI4_NUM_RULES);
    for (int r = 0; r < AXI4_NUM_RULES; r++) begin
        check_addr(AXI4_ADDR_MAP[r].start_addr);
        check_addr(AXI4_ADDR_MAP[r].start_addr + 32'h0000_0040);
        check_addr(AXI4_ADDR_MAP[r].end_addr);
        if (AXI4_ADDR_MAP[r].start_addr > 32'h0000_0000) begin
            check_addr(AXI4_ADDR_MAP[r].start_addr - 32'd1);
        end
        if (AXI4_ADDR_MAP[r].end_addr < 32'hFFFF_FFFF) begin
            check_addr(AXI4_ADDR_MAP[r].end_addr + 32'd1);
        end
    end

    // Case 2: 典型非法地址（验证自动路由至 Default Slave 且 decodeError=1）
    $display("--- Case 2: Unmapped / illegal address checks (Default Slave) ---");
    check_addr(32'h0000_1000);
    check_addr(32'h0FFF_FFFF);
    check_addr(32'h1FFF_FFFF);
    check_addr(32'h2000_2000);
    check_addr(32'h3000_0000);
    check_addr(32'hFFFF_FFFF);

    // Case 3: 200 笔随机地址混合压测（包含规则内随机偏移与全 32-bit 随机地址）
    $display("--- Case 3: 200 random addresses stress ---");
    for (int t = 0; t < 100; t++) begin
        int r_idx;
        r_idx = $urandom_range(0, AXI4_NUM_RULES - 1);
        check_addr(AXI4_ADDR_MAP[r_idx].start_addr + $urandom_range(0, 4095));
    end
    for (int t = 0; t < 100; t++) begin
        check_addr($urandom());
    end

    $display("=============================================");
    $display("TESTS=%0d  ERRORS=%0d", test_cnt, err_cnt);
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
