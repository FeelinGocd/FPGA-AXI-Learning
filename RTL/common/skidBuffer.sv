//==============================================================================
// Module  : skidBuffer
// Author  : FeelinGood
// Date    : 2026-12-26
// Function: 通用单通道寄存器切片（Skid Buffer，深度=2）
//           - 全寄存输出（inReady / outValid / outData 均由 FF 直接输出）
//           - 切断上下游 VALID/READY 组合路径，满速零气泡，任意反压不丢包
//==============================================================================
module skidBuffer #(
    parameter int DATA_W = 32
) (
    input  logic              clk,
    input  logic              rst_n,

    // 上游输入通道
    input  logic              skid_inValid,
    output logic              skid_inReady,
    input  logic [DATA_W-1:0] skid_inData,

    // 下游输出通道
    output logic              skid_outValid,
    input  logic              skid_outReady,
    output logic [DATA_W-1:0] skid_outData
);

//------------------------------------------------------------------------------
// 状态编码
//------------------------------------------------------------------------------
typedef enum logic [1:0] {
    EMPTY,
    BUSY,
    FULL
} state_e;

state_e                 state;
state_e                 next_state;

logic [DATA_W-1:0]      Data_skid;

//------------------------------------------------------------------------------
// 组合条件
//------------------------------------------------------------------------------
logic                   is_over;
logic                   is_burst;
logic                   is_skided;

// 发完当前消息就没消息
assign is_over      = !skid_inValid &&  skid_outReady;
// 发消息的同时也在接消息
assign is_burst     =  skid_inValid &&  skid_outReady;
// 上下游都卡住了
assign is_skided    =  skid_inValid && !skid_outReady;

//------------------------------------------------------------------------------
// 第一段：状态寄存器
//------------------------------------------------------------------------------
always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        state <= EMPTY;
    end
    else begin
        state <= next_state;
    end
end

//------------------------------------------------------------------------------
// 第二段：次态组合逻辑
//------------------------------------------------------------------------------
always_comb begin
    next_state = state;
    case (state)
        EMPTY: begin
            if (skid_inValid) begin
                next_state = BUSY;
            end
        end
        BUSY: begin
            if (is_over) begin
                next_state = EMPTY;
            end
            else if (is_burst) begin
                next_state = BUSY;
            end
            else if (is_skided) begin
                next_state = FULL;
            end
        end
        FULL: begin
            if (skid_outReady) begin
                next_state = BUSY;
            end
        end
        default: next_state = EMPTY;
    endcase
end

//------------------------------------------------------------------------------
// 第三段：时序逻辑
//------------------------------------------------------------------------------
always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        skid_inReady    <= 1'b1;
        skid_outData    <= '0;
        skid_outValid   <= 1'b0;
        Data_skid       <= '0;
    end
    else begin
        skid_inReady    <= 1'b1;
        skid_outValid   <= 1'b0;
        case (state)
            EMPTY: begin
                if (skid_inValid) begin
                    skid_outData    <= skid_inData;
                    skid_outValid   <= 1'b1;
                end
            end
            BUSY: begin
                if (is_over) begin
                    skid_outValid   <= 1'b0;
                end
                else if (is_burst) begin
                    skid_outData    <= skid_inData;
                    skid_outValid   <= 1'b1;
                end
                else if (is_skided) begin
                    Data_skid       <= skid_inData;
                    skid_inReady    <= 1'b0;
                    skid_outValid   <= 1'b1;
                end
                else begin
                    skid_outValid   <= 1'b1;
                end
            end
            FULL: begin    // 反压：除非 skid_outReady 来取数据，否则上游不能传数据
                skid_inReady    <= 1'b0;
                skid_outValid   <= 1'b1;
                if (skid_outReady) begin
                    skid_inReady    <= 1'b1;    // 在 skid_outReady 拉高的下一拍告诉上游有空位了
                    skid_outData    <= Data_skid;
                end
            end
            default: ;
        endcase
    end
end

endmodule
