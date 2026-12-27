//==============================================================================
// Module  : syncFifo_fwft
// Author  : FeelinGood
// Date    : 2026-12-26
// Function: 通用同钟域同步首字直通 FIFO（First-Word Fall-Through, FWFT）
//           - 二进制圈计数指针（多 1 位最高位判满/空），同钟域无需格雷码
//           - 采用标准 Valid/Ready 握手接口，可直接与 Skid Buffer / Crossbar 对接
//           - 满时不直通（inReady = !wr_full），杜绝 outReady -> inReady 组合环
//==============================================================================
module syncFifo_fwft #(
    parameter int DATA_W = 32,
    parameter int DEPTH  = 16   // 必须为 2 的幂次且 >= 4（如 4, 8, 16, 32）
) (
    input  logic                       clk,
    input  logic                       rst_n,

    // 上游写入侧（标准 Valid/Ready 握手）
    input  logic                       fifo_inValid,
    output logic                       fifo_inReady,
    input  logic [DATA_W-1:0]          fifo_inData,

    // 下游读出侧（FWFT 首字直通：非空时 outValid=1 且 outData 已是队头数据）
    output logic                       fifo_outValid,
    input  logic                       fifo_outReady,
    output logic [DATA_W-1:0]          fifo_outData,

    // 当前已存数据个数（0 ~ DEPTH）
    output logic [$clog2(DEPTH+1)-1:0] fifo_count
);

localparam int PTR_W = $clog2(DEPTH);

//------------------------------------------------------------------------------
// 存储阵列与二进制读写指针（最高位用于圈计数）
//------------------------------------------------------------------------------
logic [DATA_W-1:0]  mem [0:DEPTH-1];

logic [PTR_W:0]     pwr_bin;
logic [PTR_W:0]     pwr_bin_next;
logic [PTR_W:0]     prd_bin;
logic [PTR_W:0]     prd_bin_next;

logic               wr_full;
logic               rd_empty;
logic               wr_fire;
logic               rd_fire;

//------------------------------------------------------------------------------
// 满 / 空判定、握手控制与指针次态
//------------------------------------------------------------------------------
assign rd_empty      = (pwr_bin == prd_bin);
assign wr_full       = (pwr_bin[PTR_W] != prd_bin[PTR_W]) &&
                       (pwr_bin[PTR_W-1:0] == prd_bin[PTR_W-1:0]);

assign fifo_inReady  = !wr_full;
assign fifo_outValid = !rd_empty;
assign fifo_count    = pwr_bin - prd_bin;

assign wr_fire       = fifo_inValid  && fifo_inReady;
assign rd_fire       = fifo_outValid && fifo_outReady;

assign pwr_bin_next  = pwr_bin + {{PTR_W{1'b0}}, wr_fire};
assign prd_bin_next  = prd_bin + {{PTR_W{1'b0}}, rd_fire};

// FWFT 首字直通：直接组合读出当前队头元素
assign fifo_outData  = mem[prd_bin[PTR_W-1:0]];

//------------------------------------------------------------------------------
// 写指针更新与数据写入
//------------------------------------------------------------------------------
always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        pwr_bin <= '0;
    end
    else begin
        if (wr_fire) begin
            mem[pwr_bin[PTR_W-1:0]] <= fifo_inData;
        end
        pwr_bin <= pwr_bin_next;
    end
end

//------------------------------------------------------------------------------
// 读指针更新
//------------------------------------------------------------------------------
always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        prd_bin <= '0;
    end
    else begin
        prd_bin <= prd_bin_next;
    end
end

endmodule
