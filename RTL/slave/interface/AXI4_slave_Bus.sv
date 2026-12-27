//==============================================================================
// Module  : AXI4_slave_Bus
// Author  : FeelinGood
// Date    : 2026-12-27
// Function: 通用 AXI4 从机总线协议解析前端（与后端外设/存储体完全解耦）
//           - 上游：标准 AXI4 五通道（使用 AXI4_common_pkg 打包结构体）
//           - 下游：通用本地 1 拍同步读写接口（输出完整字节地址，不暴露 AXI 状态）
//==============================================================================
module AXI4_slave_Bus
    import AXI4_common_pkg::*;
#(
    parameter bit ENABLE_EAMONITOR = 1'b1   // 1: 支持独占访问; 0: 退化为普通从机
)
(
    input  logic                    clk,
    input  logic                    rst_n,

    // 上游：标准 AXI4 从机五通道
    input  axi4_aw_t                AXI4_slaveBus_AW,
    input  logic                    AXI4_slaveBus_AWVALID,
    output logic                    AXI4_slaveBus_AWREADY,

    input  axi4_w_t                 AXI4_slaveBus_W,
    input  logic                    AXI4_slaveBus_WVALID,
    output logic                    AXI4_slaveBus_WREADY,

    output axi4_b_t                 AXI4_slaveBus_B,
    output logic                    AXI4_slaveBus_BVALID,
    input  logic                    AXI4_slaveBus_BREADY,

    input  axi4_ar_t                AXI4_slaveBus_AR,
    input  logic                    AXI4_slaveBus_ARVALID,
    output logic                    AXI4_slaveBus_ARREADY,

    output axi4_r_t                 AXI4_slaveBus_R,
    output logic                    AXI4_slaveBus_RVALID,
    input  logic                    AXI4_slaveBus_RREADY,

    // EA monitor
    output logic                    AXI4_EAMonitor_trig_AR,
    output logic                    AXI4_EAMonitor_trig_AW,
    input  logic                    AXI4_EAMonitor_pass,

    // 下游：通用本地读写接口（1 拍同步读延迟，完整字节地址，不暴露任何 AXI 状态）
    output logic                    local_wrEn,
    output logic [AXI4_STRB_W-1:0]  local_wrStrb,
    output logic [AXI4_ADDR_W-1:0]  local_wrAddr,
    output logic [AXI4_DATA_W-1:0]  local_wrData,

    output logic                    local_rdEn,
    output logic [AXI4_ADDR_W-1:0]  local_rdAddr,
    input  logic [AXI4_DATA_W-1:0]  local_rdData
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
axi4_ar_t                   AR_r;
axi4_ar_t                   cnt_r;
axi4_ar_t                   next_addr_r;
logic                       read_error_r;

logic                       read_req;
logic                       is_read_burst;
logic                       read_streaming;
logic                       read_done;
logic                       read_error;
logic                       read_EA_success;

assign  read_req            =   (AXI4_slaveBus_AR.len >= 'd0) & AXI4_slaveBus_ARVALID;
assign  is_read_burst       =   (AXI4_slaveBus_AR.len > 8'd0);
assign  read_streaming      =   (cnt_r.len > 8'd0) & AXI4_slaveBus_RREADY;
assign  read_done           =   (cnt_r.len <= 'd0) & AXI4_slaveBus_RREADY;
assign  read_error          =   (AXI4_slaveBus_AR.burst == 2'b11) || 
                                (AXI4_slaveBus_AR.size > 3'($clog2(AXI4_STRB_W))) || 
                                (axi4_crosses_4kb(AXI4_slaveBus_AR.addr, AXI4_slaveBus_AR.size, AXI4_slaveBus_AR.len, AXI4_slaveBus_AR.burst)) ||
                                ((axi4_burst_e'(AXI4_slaveBus_AR.burst) == AXI4_BURST_WRAP) &&
                                !(AXI4_slaveBus_AR.len inside {8'd1, 8'd3, 8'd7, 8'd15}));
assign  read_EA_success     =   ENABLE_EAMONITOR && (axi4_lock_e'(AR_r.lock) == AXI4_LOCK_EXCL);
// 写状态
axi4_aw_t                   AW_r;
logic                       write_error_r;
logic                       write_pass_r;

logic                       write_req;
logic                       write_streaming;
logic                       write_done;
logic                       write_waitRESP;
logic                       write_error;
logic                       write_EA_success;

assign  write_req           =   AXI4_slaveBus_AWVALID;
assign  write_streaming     =   AXI4_slaveBus_WVALID & !AXI4_slaveBus_W.last;
assign  write_done          =   AXI4_slaveBus_WVALID & AXI4_slaveBus_W.last;
assign  write_waitRESP      =   AXI4_slaveBus_BREADY;
assign  write_error         =   (AXI4_slaveBus_AW.burst == 2'b11) ||
                                (AXI4_slaveBus_AW.size > 3'($clog2(AXI4_STRB_W))) ||
                                (axi4_crosses_4kb(AXI4_slaveBus_AW.addr, AXI4_slaveBus_AW.size, AXI4_slaveBus_AW.len, AXI4_slaveBus_AW.burst)) ||
                                ((axi4_burst_e'(AXI4_slaveBus_AW.burst) == AXI4_BURST_WRAP) &&
                                !(AXI4_slaveBus_AW.len inside {8'd1, 8'd3, 8'd7, 8'd15}));
assign  write_EA_success    =   ENABLE_EAMONITOR && (axi4_lock_e'(AW_r.lock) == AXI4_LOCK_EXCL) && write_pass_r;

// 触发检查信号
assign  AXI4_EAMonitor_trig_AR  = (state_rd == IDLE_RD) && read_req  && !read_error;
assign  AXI4_EAMonitor_trig_AW  = (state_wr == IDLE_WR) && write_req && !write_error;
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
            if (read_req)   next_state_rd = DATA_RD;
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
        IDLE_WR: if (write_req)         next_state_wr = DATA_WR;
        DATA_WR: if (write_done)        next_state_wr = RESP_WR;
        RESP_WR: if (write_waitRESP)    next_state_wr = IDLE_WR;
        default: next_state_wr = IDLE_WR;
    endcase
end

//------------------------------------------------------------------------------
// 第三段：时序逻辑
//------------------------------------------------------------------------------

// 总线逻辑 读
assign  AXI4_slaveBus_ARREADY   =   (state_rd == IDLE_RD);

// error 返回 AXI4_RESP_SLVERR
assign  AXI4_slaveBus_R.id      =   AR_r.id;
assign  AXI4_slaveBus_R.resp    =   (read_error_r) ? AXI4_RESP_SLVERR : 
                                    (read_EA_success) ? AXI4_RESP_EXOKAY : 
                                    AXI4_RESP_OKAY;
assign  AXI4_slaveBus_R.last    =   (cnt_r.len == 8'd0) && (state_rd == DATA_RD);
assign  AXI4_slaveBus_RVALID    =   (state_rd != IDLE_RD);

always_ff @( posedge clk or negedge rst_n ) begin
    if (!rst_n) begin
        AR_r                <=  '0;
        cnt_r.len           <=  '0;
        next_addr_r.addr    <=  '0;
        read_error_r        <= 1'b0;
    end
    else begin
        case (state_rd)
            IDLE_RD : begin
                if (read_req) begin
                    AR_r            <= AXI4_slaveBus_AR;
                    cnt_r.len       <= AXI4_slaveBus_AR.len;
                    read_error_r    <= read_error;
                    if (is_read_burst) begin
                        next_addr_r.addr    <= axi4_next_addr(AXI4_slaveBus_AR.addr, AXI4_slaveBus_AR.size, AXI4_slaveBus_AR.len, AXI4_slaveBus_AR.burst);
                    end
                end
            end
            DATA_RD : begin
                if (read_streaming) begin
                    cnt_r.len           <= cnt_r.len - 8'd1;
                    next_addr_r.addr    <= axi4_next_addr(next_addr_r.addr, AR_r.size, AR_r.len, AR_r.burst);
                end
            end
            default: ;
        endcase
    end
end

// 总线逻辑 写
assign  AXI4_slaveBus_AWREADY   =   (state_wr == IDLE_WR);
assign  AXI4_slaveBus_WREADY    =   (state_wr == DATA_WR);

// error 返回 AXI4_RESP_SLVERR
assign  AXI4_slaveBus_B.id      =   AW_r.id;
assign  AXI4_slaveBus_B.resp    =   (write_error_r) ? AXI4_RESP_SLVERR :
                                    (write_EA_success) ? AXI4_RESP_EXOKAY :
                                    AXI4_RESP_OKAY;
assign  AXI4_slaveBus_BVALID    =   (state_wr == RESP_WR);

always_ff @( posedge clk or negedge rst_n ) begin
    if (!rst_n) begin
        AW_r            <= '0;
        write_error_r   <= 1'b0;
        write_pass_r    <= 1'b0;
    end
    else begin
        case (state_wr)
            IDLE_WR : begin
                if (write_req) begin
                    AW_r            <= AXI4_slaveBus_AW;
                    write_error_r   <= write_error;
                    write_pass_r    <= ENABLE_EAMONITOR ? AXI4_EAMonitor_pass : 1'b1;
                end
            end
            DATA_WR : begin
                if (AXI4_slaveBus_WVALID) begin
                    if (write_streaming) begin
                        AW_r.addr   <= axi4_next_addr(AW_r.addr, AW_r.size, AW_r.len, AW_r.burst);
                    end
                end
            end
            RESP_WR : ;
            default: ;
        endcase
    end
end

//------------------------------------------------------------------------------
// 第四段：下游输出
//------------------------------------------------------------------------------
// 事务逻辑 读
assign  AXI4_slaveBus_R.data = (read_error_r) ? '0 : local_rdData;

always_comb begin
    if (!rst_n) begin
        local_rdEn   = 1'b0;
        local_rdAddr =  'd0;
    end
    else begin
        local_rdEn   = 1'b0;
        local_rdAddr =  'd0;
        case (state_rd)
            IDLE_RD : begin
                if (read_req) begin
                    local_rdEn   = (read_error) ? 1'b0 : 1'b1;
                    local_rdAddr = AXI4_slaveBus_AR.addr;
                end
            end
            DATA_RD : begin
                if (read_streaming) begin
                    local_rdEn   = (read_error_r) ? 1'b0 : 1'b1;
                    local_rdAddr = next_addr_r.addr;
                end
            end
            default: ;
        endcase
    end
end

// 事务逻辑 写
assign  local_wrEn      = AXI4_slaveBus_WVALID && AXI4_slaveBus_WREADY && !write_error_r && write_pass_r;
assign  local_wrStrb    = AXI4_slaveBus_W.strb;
assign  local_wrAddr    = AW_r.addr;
assign  local_wrData    = AXI4_slaveBus_W.data;

endmodule
