//==============================================================================
// Module  : AXI4_slave_default
// Author  : FeelinGood
// Date    : 2026-12-26
// Function: AXI4 默认从机（非法地址兜底黑洞）
//           - 写路径：接收 AW 和整笔 W 突发（直到 WLAST），B 通道原样回传 ID + DECERR
//           - 读路径：接收 AR，按 ARLEN+1 拍吐出全 0 + DECERR，末拍拉高 RLAST
//           - 读写路径完全独立并行，防止非法地址导致 Master 死等挂死系统
//==============================================================================
module AXI4_slave_default
    import AXI4_common_pkg::*;
#(
    parameter int ID_W   = 4,
    parameter int DATA_W = 32
) (
    input  logic              clk,
    input  logic              rst_n,

    // 写地址通道 (AW)
    input  logic [ID_W-1:0]   AXI4_defaultSlave_AWID,
    input  logic              AXI4_defaultSlave_AWVALID,
    output logic              AXI4_defaultSlave_AWREADY,

    // 写数据通道 (W)
    input  logic              AXI4_defaultSlave_WLAST,
    input  logic              AXI4_defaultSlave_WVALID,
    output logic              AXI4_defaultSlave_WREADY,

    // 写响应通道 (B)
    output logic [ID_W-1:0]   AXI4_defaultSlave_BID,
    output logic [1:0]        AXI4_defaultSlave_BRESP,
    output logic              AXI4_defaultSlave_BVALID,
    input  logic              AXI4_defaultSlave_BREADY,

    // 读地址通道 (AR)
    input  logic [ID_W-1:0]   AXI4_defaultSlave_ARID,
    input  logic [7:0]        AXI4_defaultSlave_ARLEN,
    input  logic              AXI4_defaultSlave_ARVALID,
    output logic              AXI4_defaultSlave_ARREADY,

    // 读数据通道 (R)
    output logic [ID_W-1:0]   AXI4_defaultSlave_RID,
    output logic [DATA_W-1:0] AXI4_defaultSlave_RDATA,
    output logic [1:0]        AXI4_defaultSlave_RRESP,
    output logic              AXI4_defaultSlave_RLAST,
    output logic              AXI4_defaultSlave_RVALID,
    input  logic              AXI4_defaultSlave_RREADY
);

//------------------------------------------------------------------------------
// 状态编码
//------------------------------------------------------------------------------
typedef enum logic { 
    IDLE_RD,
    DATA_RD
} state_rd_n;

typedef enum logic [1:0] { 
    IDLE_WR,
    DATA_WR,
    RESP_WR
} state_wr_n;

state_rd_n state_rd;
state_rd_n next_state_rd;

state_wr_n state_wr;
state_wr_n next_state_wr;

//------------------------------------------------------------------------------
// 组合条件
//------------------------------------------------------------------------------
// 读状态
logic   [ID_W-1:0]      RID_r;
logic   [7:0]           RCNT_r;

logic                   read_req;
logic                   read_done;
logic                   read_streaming;

assign  read_req        = AXI4_defaultSlave_ARVALID;
assign  read_done       = (RCNT_r <= '0) & AXI4_defaultSlave_RREADY;
assign  read_streaming  = (RCNT_r > 8'd0) & AXI4_defaultSlave_RREADY;

// 写状态
logic   [ID_W-1:0]      BID_r;

logic                   write_req;
logic                   write_done;
logic                   write_wait;

assign  write_req       = AXI4_defaultSlave_AWVALID;
assign  write_done      = AXI4_defaultSlave_WVALID & AXI4_defaultSlave_WLAST;
assign  write_wait      = AXI4_defaultSlave_BREADY;
//------------------------------------------------------------------------------
// 第一段：状态寄存器
//------------------------------------------------------------------------------
always_ff @( posedge clk or negedge rst_n ) begin
    if (!rst_n) begin
        state_rd <= IDLE_RD;
        state_wr <= IDLE_WR;
    end
    else begin
        state_rd <= next_state_rd;
        state_wr <= next_state_wr;
    end
end

//------------------------------------------------------------------------------
// 第二段：次态组合逻辑
//------------------------------------------------------------------------------
always_comb begin
    next_state_rd = state_rd;
    case (state_rd)
        IDLE_RD: begin
            if (read_req) begin
                next_state_rd = DATA_RD;
            end
        end
        DATA_RD: begin
            if (read_done) begin
                next_state_rd   = IDLE_RD;
            end
            else
                next_state_rd   = DATA_RD;
        end
        default: next_state_rd = IDLE_RD;
    endcase
end

always_comb begin
    next_state_wr = state_wr;
    case (state_wr)
        IDLE_WR: if (write_req)  next_state_wr = DATA_WR;
        DATA_WR: if (write_done) next_state_wr = RESP_WR;
        RESP_WR: if (write_wait) next_state_wr = IDLE_WR;
        default: next_state_wr = IDLE_WR;
    endcase
end

//------------------------------------------------------------------------------
// 第三段：时序逻辑
//------------------------------------------------------------------------------

assign AXI4_defaultSlave_ARREADY = (state_rd == IDLE_RD);
assign AXI4_defaultSlave_RVALID  = (state_rd == DATA_RD);
assign AXI4_defaultSlave_RID     = RID_r;
assign AXI4_defaultSlave_RRESP   = AXI4_RESP_DECERR;
assign AXI4_defaultSlave_RDATA   = '0;
assign AXI4_defaultSlave_RLAST   = (RCNT_r == 8'd0) && (state_rd == DATA_RD);

always_ff @( posedge clk or negedge rst_n ) begin
    if (!rst_n) begin
        RID_r       <=  '0;
        RCNT_r      <=  '0;
    end
    else begin
        case (state_rd)
            IDLE_RD : begin
                if (read_req) begin
                    RID_r       <= AXI4_defaultSlave_ARID;
                    RCNT_r      <= AXI4_defaultSlave_ARLEN;
                end
            end
            DATA_RD : begin
                if (read_streaming) begin
                    RCNT_r      <= RCNT_r - 8'd1;
                end
            end
            default: ;
        endcase
    end
end

assign  AXI4_defaultSlave_AWREADY   = (state_wr == IDLE_WR);
assign  AXI4_defaultSlave_WREADY    = (state_wr == DATA_WR);
assign  AXI4_defaultSlave_BRESP     = AXI4_RESP_DECERR;
assign  AXI4_defaultSlave_BVALID    = (state_wr == RESP_WR);
assign  AXI4_defaultSlave_BID       = BID_r;

always_ff @( posedge clk or negedge rst_n ) begin
    if (!rst_n) begin
        BID_r                   <=  '0;
    end
    else begin
        case (state_wr)
            IDLE_WR : if (write_req) BID_r      <= AXI4_defaultSlave_AWID;
            DATA_WR : ;
            RESP_WR : ;
            default: ;
        endcase
    end
end

endmodule
