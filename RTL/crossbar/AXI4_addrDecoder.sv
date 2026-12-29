//==============================================================================
// Module  : AXI4_addrDecoder
// Author  : FeelinGood
// Date    : 2026-12-28
// Function: AXI4 地址译码与 AxREGION 生成器（纯组合逻辑，直接引用全局内存地图）
//           - 读取 AXI4_crossbar_pkg::AXI4_ADDR_MAP 匹配闭区间 [start_addr, end_addr]
//           - 索引越小优先级越高（Rule 0 > Rule 1 > ...）
//           - 未命中任何规则时自动路由至 Default Slave（AXI4_DEFAULT_SLAVE_ID）
//==============================================================================
module AXI4_addrDecoder
    import  AXI4_common_pkg::*,
            AXI4_crossbar_pkg::*;
(
    input  logic [AXI4_ADDR_W-1:0]      AXI4_addrDecoder_addr,

    output logic [AXI4_SLAVE_ID_W-1:0]  AXI4_addrDecoder_slaveId,
    output logic [AXI4_NUM_SLAVES:0]    AXI4_addrDecoder_slaveSelect,
    output logic [3:0]                  AXI4_addrDecoder_region,
    output logic                        AXI4_addrDecoder_decodeError
);

logic   [AXI4_NUM_RULES-1:0]    hit_rule;

// 命中哪一条规则
always_comb begin
    integer i;
    for (i = 0; i < AXI4_NUM_RULES; i++) begin
        hit_rule[i] = ((AXI4_addrDecoder_addr >= AXI4_ADDR_MAP[i].start_addr) && (AXI4_addrDecoder_addr <= AXI4_ADDR_MAP[i].end_addr)) ? 1'b1 : 1'b0;
    end
end

// 根据命中的规则 id 从顶层向下找正确的 region
always_comb begin
    integer j;
    AXI4_addrDecoder_slaveId     = AXI4_SLAVE_ID_W'(AXI4_DEFAULT_SLAVE_ID);
    AXI4_addrDecoder_region      = 4'd0;
    AXI4_addrDecoder_decodeError = 1'b1;
    for (j = AXI4_NUM_RULES - 1; j >= 0; j--) begin
        if (hit_rule[j]) begin
            AXI4_addrDecoder_slaveId    = AXI4_ADDR_MAP[j].slave_id;
            AXI4_addrDecoder_region     = AXI4_ADDR_MAP[j].region;
            AXI4_addrDecoder_decodeError= 1'b0;
        end
    end
end

assign AXI4_addrDecoder_slaveSelect =   {{AXI4_NUM_SLAVES{1'b0}}, 1'b1} << AXI4_addrDecoder_slaveId;

endmodule
