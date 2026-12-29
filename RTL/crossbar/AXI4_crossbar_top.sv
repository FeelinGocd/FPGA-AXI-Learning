//==============================================================================
// Module  : AXI4_crossbar_top
// Author  : FeelinGood
// Date    : 2026-12-29
// Function: 全参数化 M×S AXI4 非一致性交换矩阵（单层平铺互联，内置 Default Slave）
//           - 主/从机数量与地址映射均由 AXI4_crossbar_pkg 统一控制
//           - ID 约定：各主机仅允许使用低 AXI4_LOCAL_ID_W 位（高位必须为 0）；
//             Crossbar 去程在高 AXI4_MASTER_ID_W 位填入来源主机号，回程按高位分流并清 0
//           - 读/写五通道完全独立并行：集成地址译码(AxREGION)、同 ID 跨从机保序、
//             QoS+老化仲裁、双 FIFO 写数据保序与内置 Default Slave 兜底
//==============================================================================
module AXI4_crossbar_top
    import AXI4_common_pkg::*,
           AXI4_crossbar_pkg::*;
(
    input  logic                                clk,
    input  logic                                rst_n,

    //--------------------------------------------------------------------------
    // 上游：M 个主机接口（0 ~ AXI4_NUM_MASTERS-1）
    //--------------------------------------------------------------------------
    input  axi4_aw_t [AXI4_NUM_MASTERS-1:0]     AXI4_xbarMaster_AW,
    input  logic     [AXI4_NUM_MASTERS-1:0]     AXI4_xbarMaster_AWVALID,
    output logic     [AXI4_NUM_MASTERS-1:0]     AXI4_xbarMaster_AWREADY,

    input  axi4_w_t  [AXI4_NUM_MASTERS-1:0]     AXI4_xbarMaster_W,
    input  logic     [AXI4_NUM_MASTERS-1:0]     AXI4_xbarMaster_WVALID,
    output logic     [AXI4_NUM_MASTERS-1:0]     AXI4_xbarMaster_WREADY,

    output axi4_b_t  [AXI4_NUM_MASTERS-1:0]     AXI4_xbarMaster_B,
    output logic     [AXI4_NUM_MASTERS-1:0]     AXI4_xbarMaster_BVALID,
    input  logic     [AXI4_NUM_MASTERS-1:0]     AXI4_xbarMaster_BREADY,

    input  axi4_ar_t [AXI4_NUM_MASTERS-1:0]     AXI4_xbarMaster_AR,
    input  logic     [AXI4_NUM_MASTERS-1:0]     AXI4_xbarMaster_ARVALID,
    output logic     [AXI4_NUM_MASTERS-1:0]     AXI4_xbarMaster_ARREADY,

    output axi4_r_t  [AXI4_NUM_MASTERS-1:0]     AXI4_xbarMaster_R,
    output logic     [AXI4_NUM_MASTERS-1:0]     AXI4_xbarMaster_RVALID,
    input  logic     [AXI4_NUM_MASTERS-1:0]     AXI4_xbarMaster_RREADY,

    //--------------------------------------------------------------------------
    // 下游：S 个外部有效从机接口（0 ~ AXI4_NUM_SLAVES-1；Default Slave 已内置）
    //--------------------------------------------------------------------------
    output axi4_aw_t [AXI4_NUM_SLAVES-1:0]      AXI4_xbarSlave_AW,
    output logic     [AXI4_NUM_SLAVES-1:0]      AXI4_xbarSlave_AWVALID,
    input  logic     [AXI4_NUM_SLAVES-1:0]      AXI4_xbarSlave_AWREADY,

    output axi4_w_t  [AXI4_NUM_SLAVES-1:0]      AXI4_xbarSlave_W,
    output logic     [AXI4_NUM_SLAVES-1:0]      AXI4_xbarSlave_WVALID,
    input  logic     [AXI4_NUM_SLAVES-1:0]      AXI4_xbarSlave_WREADY,

    input  axi4_b_t  [AXI4_NUM_SLAVES-1:0]      AXI4_xbarSlave_B,
    input  logic     [AXI4_NUM_SLAVES-1:0]      AXI4_xbarSlave_BVALID,
    output logic     [AXI4_NUM_SLAVES-1:0]      AXI4_xbarSlave_BREADY,

    output axi4_ar_t [AXI4_NUM_SLAVES-1:0]      AXI4_xbarSlave_AR,
    output logic     [AXI4_NUM_SLAVES-1:0]      AXI4_xbarSlave_ARVALID,
    input  logic     [AXI4_NUM_SLAVES-1:0]      AXI4_xbarSlave_ARREADY,

    input  axi4_r_t  [AXI4_NUM_SLAVES-1:0]      AXI4_xbarSlave_R,
    input  logic     [AXI4_NUM_SLAVES-1:0]      AXI4_xbarSlave_RVALID,
    output logic     [AXI4_NUM_SLAVES-1:0]      AXI4_xbarSlave_RREADY
);

//==============================================================================
// 一、内部线网声明（按硬件归属分类）
//==============================================================================
//------------------------------------------------------------------------------
// 统一内部从机总线（0 ~ S-1 直连外部真实从机，末尾槽位接内置 Default Slave）
//------------------------------------------------------------------------------
axi4_aw_t [AXI4_TOTAL_SLAVES-1:0]                           intSlave_AW;
logic     [AXI4_TOTAL_SLAVES-1:0]                           intSlave_AWVALID;
logic     [AXI4_TOTAL_SLAVES-1:0]                           intSlave_AWREADY;

axi4_w_t  [AXI4_TOTAL_SLAVES-1:0]                           intSlave_W;
logic     [AXI4_TOTAL_SLAVES-1:0]                           intSlave_WVALID;
logic     [AXI4_TOTAL_SLAVES-1:0]                           intSlave_WREADY;

axi4_b_t  [AXI4_TOTAL_SLAVES-1:0]                           intSlave_B;
logic     [AXI4_TOTAL_SLAVES-1:0]                           intSlave_BVALID;
logic     [AXI4_TOTAL_SLAVES-1:0]                           intSlave_BREADY;

axi4_ar_t [AXI4_TOTAL_SLAVES-1:0]                           intSlave_AR;
logic     [AXI4_TOTAL_SLAVES-1:0]                           intSlave_ARVALID;
logic     [AXI4_TOTAL_SLAVES-1:0]                           intSlave_ARREADY;

axi4_r_t  [AXI4_TOTAL_SLAVES-1:0]                           intSlave_R;
logic     [AXI4_TOTAL_SLAVES-1:0]                           intSlave_RVALID;
logic     [AXI4_TOTAL_SLAVES-1:0]                           intSlave_RREADY;

//------------------------------------------------------------------------------
// 主机侧模块线网（读 3 + 写 4，每主机 m 各自独立 1 份）
//------------------------------------------------------------------------------
// AR 译码
logic [AXI4_NUM_MASTERS-1:0][AXI4_ADDR_W-1:0]               AR_AXI4_addrDecoder_addr;
logic [AXI4_NUM_MASTERS-1:0][AXI4_SLAVE_ID_W-1:0]           AR_AXI4_addrDecoder_slaveId;
logic [AXI4_NUM_MASTERS-1:0][AXI4_TOTAL_SLAVES-1:0]         AR_AXI4_addrDecoder_slaveSelect;
logic [AXI4_NUM_MASTERS-1:0][3:0]                           AR_AXI4_addrDecoder_region;
logic [AXI4_NUM_MASTERS-1:0]                                AR_AXI4_addrDecoder_decodeError;

// AR 记分牌
logic [AXI4_NUM_MASTERS-1:0][AXI4_ID_W-1:0]                 AR_AXI4_idScoreboard_AxID;
logic [AXI4_NUM_MASTERS-1:0][AXI4_SLAVE_ID_W-1:0]           AR_AXI4_idScoreboard_slaveId;
logic [AXI4_NUM_MASTERS-1:0]                                AR_AXI4_idScoreboard_allow;
logic [AXI4_NUM_MASTERS-1:0]                                AR_AXI4_idScoreboard_AxTrig;
logic [AXI4_NUM_MASTERS-1:0]                                AR_AXI4_idScoreboard_respTrig;
logic [AXI4_NUM_MASTERS-1:0][AXI4_ID_W-1:0]                 AR_AXI4_idScoreboard_respID;

// R 轮询仲裁
logic [AXI4_NUM_MASTERS-1:0][AXI4_TOTAL_SLAVES-1:0]         R_AXI4_rrArbiter_req;
logic [AXI4_NUM_MASTERS-1:0]                                R_AXI4_rrArbiter_ready;
logic [AXI4_NUM_MASTERS-1:0]                                R_AXI4_rrArbiter_grantValid;
logic [AXI4_NUM_MASTERS-1:0][AXI4_TOTAL_SLAVES-1:0]         R_AXI4_rrArbiter_grant;
logic [AXI4_NUM_MASTERS-1:0][AXI4_SLAVE_ID_W-1:0]           R_AXI4_rrArbiter_grantId;

// AW 译码
logic [AXI4_NUM_MASTERS-1:0][AXI4_ADDR_W-1:0]               AW_AXI4_addrDecoder_addr;
logic [AXI4_NUM_MASTERS-1:0][AXI4_SLAVE_ID_W-1:0]           AW_AXI4_addrDecoder_slaveId;
logic [AXI4_NUM_MASTERS-1:0][AXI4_TOTAL_SLAVES-1:0]         AW_AXI4_addrDecoder_slaveSelect;
logic [AXI4_NUM_MASTERS-1:0][3:0]                           AW_AXI4_addrDecoder_region;
logic [AXI4_NUM_MASTERS-1:0]                                AW_AXI4_addrDecoder_decodeError;

// AW 记分牌
logic [AXI4_NUM_MASTERS-1:0][AXI4_ID_W-1:0]                 AW_AXI4_idScoreboard_AxID;
logic [AXI4_NUM_MASTERS-1:0][AXI4_SLAVE_ID_W-1:0]           AW_AXI4_idScoreboard_slaveId;
logic [AXI4_NUM_MASTERS-1:0]                                AW_AXI4_idScoreboard_allow;
logic [AXI4_NUM_MASTERS-1:0]                                AW_AXI4_idScoreboard_AxTrig;
logic [AXI4_NUM_MASTERS-1:0]                                AW_AXI4_idScoreboard_respTrig;
logic [AXI4_NUM_MASTERS-1:0][AXI4_ID_W-1:0]                 AW_AXI4_idScoreboard_respID;

// 主机侧 W 目标从机队列
logic [AXI4_NUM_MASTERS-1:0]                                masterW_fifo_inValid;
logic [AXI4_NUM_MASTERS-1:0]                                masterW_fifo_inReady;
logic [AXI4_NUM_MASTERS-1:0][AXI4_SLAVE_ID_W-1:0]           masterW_fifo_inData;
logic [AXI4_NUM_MASTERS-1:0]                                masterW_fifo_outValid;
logic [AXI4_NUM_MASTERS-1:0]                                masterW_fifo_outReady;
logic [AXI4_NUM_MASTERS-1:0][AXI4_SLAVE_ID_W-1:0]           masterW_fifo_outData;
logic [AXI4_NUM_MASTERS-1:0]                                W_masterMatch;

// B 轮询仲裁
logic [AXI4_NUM_MASTERS-1:0][AXI4_TOTAL_SLAVES-1:0]         B_AXI4_rrArbiter_req;
logic [AXI4_NUM_MASTERS-1:0]                                B_AXI4_rrArbiter_ready;
logic [AXI4_NUM_MASTERS-1:0]                                B_AXI4_rrArbiter_grantValid;
logic [AXI4_NUM_MASTERS-1:0][AXI4_TOTAL_SLAVES-1:0]         B_AXI4_rrArbiter_grant;
logic [AXI4_NUM_MASTERS-1:0][AXI4_SLAVE_ID_W-1:0]           B_AXI4_rrArbiter_grantId;

//------------------------------------------------------------------------------
// 从机侧模块线网（读 1 + 写 2，每从机 s 各自独立 1 份）
//------------------------------------------------------------------------------
// AR QoS 仲裁 & R 回包目标主机号
logic [AXI4_TOTAL_SLAVES-1:0][AXI4_NUM_MASTERS-1:0]         AR_AXI4_qosArbiter_req;
logic [AXI4_TOTAL_SLAVES-1:0][AXI4_NUM_MASTERS-1:0][3:0]    AR_AXI4_qosArbiter_qos;
logic [AXI4_TOTAL_SLAVES-1:0]                               AR_AXI4_qosArbiter_ready;
logic [AXI4_TOTAL_SLAVES-1:0]                               AR_AXI4_qosArbiter_grantValid;
logic [AXI4_TOTAL_SLAVES-1:0][AXI4_NUM_MASTERS-1:0]         AR_AXI4_qosArbiter_grant;
logic [AXI4_TOTAL_SLAVES-1:0][AXI4_MASTER_ID_W-1:0]         AR_AXI4_qosArbiter_grantId;
logic [AXI4_TOTAL_SLAVES-1:0][AXI4_MASTER_ID_W-1:0]         R_destMaster;

// AW QoS 仲裁 & B 回包目标主机号
logic [AXI4_TOTAL_SLAVES-1:0][AXI4_NUM_MASTERS-1:0]         AW_AXI4_qosArbiter_req;
logic [AXI4_TOTAL_SLAVES-1:0][AXI4_NUM_MASTERS-1:0][3:0]    AW_AXI4_qosArbiter_qos;
logic [AXI4_TOTAL_SLAVES-1:0]                               AW_AXI4_qosArbiter_ready;
logic [AXI4_TOTAL_SLAVES-1:0]                               AW_AXI4_qosArbiter_grantValid;
logic [AXI4_TOTAL_SLAVES-1:0][AXI4_NUM_MASTERS-1:0]         AW_AXI4_qosArbiter_grant;
logic [AXI4_TOTAL_SLAVES-1:0][AXI4_MASTER_ID_W-1:0]         AW_AXI4_qosArbiter_grantId;
logic [AXI4_TOTAL_SLAVES-1:0][AXI4_MASTER_ID_W-1:0]         B_destMaster;

// 从机侧 W 赢家主机队列
logic [AXI4_TOTAL_SLAVES-1:0]                               slaveW_fifo_inValid;
logic [AXI4_TOTAL_SLAVES-1:0]                               slaveW_fifo_inReady;
logic [AXI4_TOTAL_SLAVES-1:0][AXI4_MASTER_ID_W-1:0]         slaveW_fifo_inData;
logic [AXI4_TOTAL_SLAVES-1:0]                               slaveW_fifo_outValid;
logic [AXI4_TOTAL_SLAVES-1:0]                               slaveW_fifo_outReady;
logic [AXI4_TOTAL_SLAVES-1:0][AXI4_MASTER_ID_W-1:0]         slaveW_fifo_outData;
logic [AXI4_TOTAL_SLAVES-1:0]                               W_slaveMatch;

//==============================================================================
// 二、通道信号连线（全参数化 M 主 × (S+1) 从）
//==============================================================================
//------------------------------------------------------------------------------
// 0. 外部 S 个有效从机接口直连统一内部从机总线前 S 槽
//------------------------------------------------------------------------------
assign AXI4_xbarSlave_AW                                    = intSlave_AW     [AXI4_NUM_SLAVES-1:0];
assign AXI4_xbarSlave_AWVALID                               = intSlave_AWVALID[AXI4_NUM_SLAVES-1:0];
assign intSlave_AWREADY[AXI4_NUM_SLAVES-1:0]                = AXI4_xbarSlave_AWREADY;

assign AXI4_xbarSlave_W                                     = intSlave_W      [AXI4_NUM_SLAVES-1:0];
assign AXI4_xbarSlave_WVALID                                = intSlave_WVALID [AXI4_NUM_SLAVES-1:0];
assign intSlave_WREADY [AXI4_NUM_SLAVES-1:0]                = AXI4_xbarSlave_WREADY;

assign intSlave_B      [AXI4_NUM_SLAVES-1:0]                = AXI4_xbarSlave_B;
assign intSlave_BVALID [AXI4_NUM_SLAVES-1:0]                = AXI4_xbarSlave_BVALID;
assign AXI4_xbarSlave_BREADY                                = intSlave_BREADY [AXI4_NUM_SLAVES-1:0];

assign AXI4_xbarSlave_AR                                    = intSlave_AR     [AXI4_NUM_SLAVES-1:0];
assign AXI4_xbarSlave_ARVALID                               = intSlave_ARVALID[AXI4_NUM_SLAVES-1:0];
assign intSlave_ARREADY[AXI4_NUM_SLAVES-1:0]                = AXI4_xbarSlave_ARREADY;

assign intSlave_R      [AXI4_NUM_SLAVES-1:0]                = AXI4_xbarSlave_R;
assign intSlave_RVALID [AXI4_NUM_SLAVES-1:0]                = AXI4_xbarSlave_RVALID;
assign AXI4_xbarSlave_RREADY                                = intSlave_RREADY [AXI4_NUM_SLAVES-1:0];

//------------------------------------------------------------------------------
// 1. AR 地址译码与同 ID 保序记分牌连线（每主机 m）
//------------------------------------------------------------------------------
generate
    for (genvar m = 0; m < AXI4_NUM_MASTERS; m++) begin : gen_wire_ar_master
        assign AR_AXI4_addrDecoder_addr[m]                  = AXI4_xbarMaster_AR[m].addr;

        assign AR_AXI4_idScoreboard_AxID[m]                 = AXI4_xbarMaster_AR[m].id;
        assign AR_AXI4_idScoreboard_slaveId[m]              = AR_AXI4_addrDecoder_slaveId[m];
        assign AR_AXI4_idScoreboard_AxTrig[m]               = AXI4_xbarMaster_ARVALID[m] && AXI4_xbarMaster_ARREADY[m];
        assign AR_AXI4_idScoreboard_respTrig[m]             = AXI4_xbarMaster_RVALID[m]  && AXI4_xbarMaster_RREADY[m] && AXI4_xbarMaster_R[m].last;
        assign AR_AXI4_idScoreboard_respID[m]               = AXI4_xbarMaster_R[m].id;

        assign AXI4_xbarMaster_ARREADY[m]                   = AR_AXI4_idScoreboard_allow[m] &&
                                                              AR_AXI4_qosArbiter_grant[AR_AXI4_addrDecoder_slaveId[m]][m] &&
                                                              intSlave_ARREADY[AR_AXI4_addrDecoder_slaveId[m]];
    end
endgenerate

//------------------------------------------------------------------------------
// 2. AR 从机侧 QoS 仲裁与出口驱动（每从机 s：填 region + 高位贴主机号）
//------------------------------------------------------------------------------
generate
    for (genvar s = 0; s < AXI4_TOTAL_SLAVES; s++) begin : gen_wire_ar_slave
        for (genvar m = 0; m < AXI4_NUM_MASTERS; m++) begin : gen_ar_req
            assign AR_AXI4_qosArbiter_req[s][m]             = AXI4_xbarMaster_ARVALID[m] &&
                                                              AR_AXI4_addrDecoder_slaveSelect[m][s] &&
                                                              AR_AXI4_idScoreboard_allow[m];
            assign AR_AXI4_qosArbiter_qos[s][m]             = AXI4_xbarMaster_AR[m].qos;
        end
        assign AR_AXI4_qosArbiter_ready[s]                  = intSlave_ARREADY[s];

        axi4_ar_t AR_winMaster;
        assign AR_winMaster                                 = AXI4_xbarMaster_AR[AR_AXI4_qosArbiter_grantId[s]];
        assign intSlave_ARVALID[s]                          = AR_AXI4_qosArbiter_grantValid[s];
        assign intSlave_AR[s]                               = '{
            id    : {AR_AXI4_qosArbiter_grantId[s], AR_winMaster.id[AXI4_LOCAL_ID_W-1:0]},
            addr  : AR_winMaster.addr,
            len   : AR_winMaster.len,
            size  : AR_winMaster.size,
            burst : AR_winMaster.burst,
            lock  : AR_winMaster.lock,
            cache : AR_winMaster.cache,
            prot  : AR_winMaster.prot,
            qos   : AR_winMaster.qos,
            region: AR_AXI4_addrDecoder_region[AR_AXI4_qosArbiter_grantId[s]]
        };
    end
endgenerate

//------------------------------------------------------------------------------
// 3. R 回程分流、主机侧轮询与出口驱动（高位抹 0 还原）
//------------------------------------------------------------------------------
generate
    for (genvar s = 0; s < AXI4_TOTAL_SLAVES; s++) begin : gen_wire_r_slave
        assign R_destMaster[s]                              = intSlave_R[s].id[AXI4_ID_W-1 -: AXI4_MASTER_ID_W];
        assign intSlave_RREADY[s]                           = R_AXI4_rrArbiter_grant[R_destMaster[s]][s] &&
                                                              AXI4_xbarMaster_RREADY[R_destMaster[s]];
    end

    for (genvar m = 0; m < AXI4_NUM_MASTERS; m++) begin : gen_wire_r_master
        for (genvar s = 0; s < AXI4_TOTAL_SLAVES; s++) begin : gen_r_req
            assign R_AXI4_rrArbiter_req[m][s]               = intSlave_RVALID[s] && (R_destMaster[s] == AXI4_MASTER_ID_W'(m));
        end
        assign R_AXI4_rrArbiter_ready[m]                    = AXI4_xbarMaster_RREADY[m];

        axi4_r_t R_winSlave;
        assign R_winSlave                                   = intSlave_R[R_AXI4_rrArbiter_grantId[m]];
        assign AXI4_xbarMaster_RVALID[m]                    = R_AXI4_rrArbiter_grantValid[m];
        assign AXI4_xbarMaster_R[m]                         = '{
            id  : {{AXI4_MASTER_ID_W{1'b0}}, R_winSlave.id[AXI4_LOCAL_ID_W-1:0]},
            data: R_winSlave.data,
            resp: R_winSlave.resp,
            last: R_winSlave.last
        };
    end
endgenerate

//------------------------------------------------------------------------------
// 4. AW 地址译码与同 ID 保序记分牌连线（每主机 m，B 握手即销账）
//------------------------------------------------------------------------------
generate
    for (genvar m = 0; m < AXI4_NUM_MASTERS; m++) begin : gen_wire_aw_master
        assign AW_AXI4_addrDecoder_addr[m]                  = AXI4_xbarMaster_AW[m].addr;

        assign AW_AXI4_idScoreboard_AxID[m]                 = AXI4_xbarMaster_AW[m].id;
        assign AW_AXI4_idScoreboard_slaveId[m]              = AW_AXI4_addrDecoder_slaveId[m];
        assign AW_AXI4_idScoreboard_AxTrig[m]               = AXI4_xbarMaster_AWVALID[m] && AXI4_xbarMaster_AWREADY[m];
        assign AW_AXI4_idScoreboard_respTrig[m]             = AXI4_xbarMaster_BVALID[m]  && AXI4_xbarMaster_BREADY[m];
        assign AW_AXI4_idScoreboard_respID[m]               = AXI4_xbarMaster_B[m].id;

        assign AXI4_xbarMaster_AWREADY[m]                   = AW_AXI4_idScoreboard_allow[m] &&
                                                              masterW_fifo_inReady[m] &&
                                                              AW_AXI4_qosArbiter_grant[AW_AXI4_addrDecoder_slaveId[m]][m] &&
                                                              intSlave_AWREADY[AW_AXI4_addrDecoder_slaveId[m]] &&
                                                              slaveW_fifo_inReady[AW_AXI4_addrDecoder_slaveId[m]];
    end
endgenerate

//------------------------------------------------------------------------------
// 5. AW 从机侧 QoS 仲裁与出口驱动（每从机 s：多两处 W-FIFO 防满安全门）
//------------------------------------------------------------------------------
generate
    for (genvar s = 0; s < AXI4_TOTAL_SLAVES; s++) begin : gen_wire_aw_slave
        for (genvar m = 0; m < AXI4_NUM_MASTERS; m++) begin : gen_aw_req
            assign AW_AXI4_qosArbiter_req[s][m]             = AXI4_xbarMaster_AWVALID[m] &&
                                                              AW_AXI4_addrDecoder_slaveSelect[m][s] &&
                                                              AW_AXI4_idScoreboard_allow[m] &&
                                                              masterW_fifo_inReady[m] &&
                                                              slaveW_fifo_inReady[s];
            assign AW_AXI4_qosArbiter_qos[s][m]             = AXI4_xbarMaster_AW[m].qos;
        end
        assign AW_AXI4_qosArbiter_ready[s]                  = intSlave_AWREADY[s] && slaveW_fifo_inReady[s];

        axi4_aw_t AW_winMaster;
        assign AW_winMaster                                 = AXI4_xbarMaster_AW[AW_AXI4_qosArbiter_grantId[s]];
        assign intSlave_AWVALID[s]                          = AW_AXI4_qosArbiter_grantValid[s];
        assign intSlave_AW[s]                               = '{
            id    : {AW_AXI4_qosArbiter_grantId[s], AW_winMaster.id[AXI4_LOCAL_ID_W-1:0]},
            addr  : AW_winMaster.addr,
            len   : AW_winMaster.len,
            size  : AW_winMaster.size,
            burst : AW_winMaster.burst,
            lock  : AW_winMaster.lock,
            cache : AW_winMaster.cache,
            prot  : AW_winMaster.prot,
            qos   : AW_winMaster.qos,
            region: AW_AXI4_addrDecoder_region[AW_AXI4_qosArbiter_grantId[s]]
        };
    end
endgenerate

//------------------------------------------------------------------------------
// 6. W 双 FIFO 排队与双向对号导通（AW 成交入队，WLAST 成交出队）
//------------------------------------------------------------------------------
generate
    for (genvar m = 0; m < AXI4_NUM_MASTERS; m++) begin : gen_wire_w_master
        logic [AXI4_SLAVE_ID_W-1:0]                         W_tgtSlave;

        assign masterW_fifo_inValid[m]                      = AXI4_xbarMaster_AWVALID[m] && AXI4_xbarMaster_AWREADY[m];
        assign masterW_fifo_inData[m]                       = AW_AXI4_addrDecoder_slaveId[m];

        assign W_tgtSlave                                   = masterW_fifo_outValid[m] ? masterW_fifo_outData[m] : '0;
        assign W_masterMatch[m]                             = masterW_fifo_outValid[m] &&
                                                              slaveW_fifo_outValid[W_tgtSlave] &&
                                                              (slaveW_fifo_outData[W_tgtSlave] == AXI4_MASTER_ID_W'(m));

        assign AXI4_xbarMaster_WREADY[m]                    = W_masterMatch[m] && intSlave_WREADY[W_tgtSlave];
        assign masterW_fifo_outReady[m]                     = AXI4_xbarMaster_WVALID[m] && AXI4_xbarMaster_WREADY[m] && AXI4_xbarMaster_W[m].last;
    end

    for (genvar s = 0; s < AXI4_TOTAL_SLAVES; s++) begin : gen_wire_w_slave
        logic [AXI4_MASTER_ID_W-1:0]                        W_srcMaster;

        assign slaveW_fifo_inValid[s]                       = intSlave_AWVALID[s] && intSlave_AWREADY[s];
        assign slaveW_fifo_inData[s]                        = AW_AXI4_qosArbiter_grantId[s];

        assign W_srcMaster                                  = slaveW_fifo_outValid[s] ? slaveW_fifo_outData[s] : '0;
        assign W_slaveMatch[s]                              = slaveW_fifo_outValid[s] &&
                                                              masterW_fifo_outValid[W_srcMaster] &&
                                                              (masterW_fifo_outData[W_srcMaster] == AXI4_SLAVE_ID_W'(s));

        assign intSlave_W[s]                                = W_slaveMatch[s] ? AXI4_xbarMaster_W[W_srcMaster] : '0;
        assign intSlave_WVALID[s]                           = W_slaveMatch[s] && AXI4_xbarMaster_WVALID[W_srcMaster];
        assign slaveW_fifo_outReady[s]                      = intSlave_WVALID[s] && intSlave_WREADY[s] && intSlave_W[s].last;
    end
endgenerate

//------------------------------------------------------------------------------
// 7. B 回程分流、主机侧轮询与出口驱动（与 R 对称，高位抹 0 还原）
//------------------------------------------------------------------------------
generate
    for (genvar s = 0; s < AXI4_TOTAL_SLAVES; s++) begin : gen_wire_b_slave
        assign B_destMaster[s]                              = intSlave_B[s].id[AXI4_ID_W-1 -: AXI4_MASTER_ID_W];
        assign intSlave_BREADY[s]                           = B_AXI4_rrArbiter_grant[B_destMaster[s]][s] &&
                                                              AXI4_xbarMaster_BREADY[B_destMaster[s]];
    end

    for (genvar m = 0; m < AXI4_NUM_MASTERS; m++) begin : gen_wire_b_master
        for (genvar s = 0; s < AXI4_TOTAL_SLAVES; s++) begin : gen_b_req
            assign B_AXI4_rrArbiter_req[m][s]               = intSlave_BVALID[s] && (B_destMaster[s] == AXI4_MASTER_ID_W'(m));
        end
        assign B_AXI4_rrArbiter_ready[m]                    = AXI4_xbarMaster_BREADY[m];

        axi4_b_t B_winSlave;
        assign B_winSlave                                   = intSlave_B[B_AXI4_rrArbiter_grantId[m]];
        assign AXI4_xbarMaster_BVALID[m]                    = B_AXI4_rrArbiter_grantValid[m];
        assign AXI4_xbarMaster_B[m]                         = '{
            id  : {{AXI4_MASTER_ID_W{1'b0}}, B_winSlave.id[AXI4_LOCAL_ID_W-1:0]},
            resp: B_winSlave.resp
        };
    end
endgenerate

//==============================================================================
// 三、模块统一例化（按硬件归属分 3 块：主机侧 / 从机侧 / 内置 Default Slave）
//==============================================================================
//------------------------------------------------------------------------------
// 1. 主机侧例化（每主机 7 个：读 3 + 写 4）
//------------------------------------------------------------------------------
generate
    for (genvar m = 0; m < AXI4_NUM_MASTERS; m++) begin : gen_inst_master
        AXI4_addrDecoder u_AR_AXI4_addrDecoder (
            .AXI4_addrDecoder_addr              (AR_AXI4_addrDecoder_addr[m]),
            .AXI4_addrDecoder_slaveId           (AR_AXI4_addrDecoder_slaveId[m]),
            .AXI4_addrDecoder_slaveSelect       (AR_AXI4_addrDecoder_slaveSelect[m]),
            .AXI4_addrDecoder_region            (AR_AXI4_addrDecoder_region[m]),
            .AXI4_addrDecoder_decodeError       (AR_AXI4_addrDecoder_decodeError[m])
        );

        AXI4_idScoreboard u_AR_AXI4_idScoreboard (
            .clk                                (clk),
            .rst_n                              (rst_n),
            .AXI4_idScoreboard_AxID             (AR_AXI4_idScoreboard_AxID[m]),
            .AXI4_idScoreboard_slaveId          (AR_AXI4_idScoreboard_slaveId[m]),
            .AXI4_idScoreboard_allow            (AR_AXI4_idScoreboard_allow[m]),
            .AXI4_idScoreboard_AxTrig           (AR_AXI4_idScoreboard_AxTrig[m]),
            .AXI4_idScoreboard_respTrig         (AR_AXI4_idScoreboard_respTrig[m]),
            .AXI4_idScoreboard_respID           (AR_AXI4_idScoreboard_respID[m])
        );

        AXI4_rrArbiter u_R_AXI4_rrArbiter (
            .clk                                (clk),
            .rst_n                              (rst_n),
            .AXI4_rrArbiter_req                 (R_AXI4_rrArbiter_req[m]),
            .AXI4_rrArbiter_ready               (R_AXI4_rrArbiter_ready[m]),
            .AXI4_rrArbiter_grantValid          (R_AXI4_rrArbiter_grantValid[m]),
            .AXI4_rrArbiter_grant               (R_AXI4_rrArbiter_grant[m]),
            .AXI4_rrArbiter_grantId             (R_AXI4_rrArbiter_grantId[m])
        );

        AXI4_addrDecoder u_AW_AXI4_addrDecoder (
            .AXI4_addrDecoder_addr              (AW_AXI4_addrDecoder_addr[m]),
            .AXI4_addrDecoder_slaveId           (AW_AXI4_addrDecoder_slaveId[m]),
            .AXI4_addrDecoder_slaveSelect       (AW_AXI4_addrDecoder_slaveSelect[m]),
            .AXI4_addrDecoder_region            (AW_AXI4_addrDecoder_region[m]),
            .AXI4_addrDecoder_decodeError       (AW_AXI4_addrDecoder_decodeError[m])
        );

        AXI4_idScoreboard u_AW_AXI4_idScoreboard (
            .clk                                (clk),
            .rst_n                              (rst_n),
            .AXI4_idScoreboard_AxID             (AW_AXI4_idScoreboard_AxID[m]),
            .AXI4_idScoreboard_slaveId          (AW_AXI4_idScoreboard_slaveId[m]),
            .AXI4_idScoreboard_allow            (AW_AXI4_idScoreboard_allow[m]),
            .AXI4_idScoreboard_AxTrig           (AW_AXI4_idScoreboard_AxTrig[m]),
            .AXI4_idScoreboard_respTrig         (AW_AXI4_idScoreboard_respTrig[m]),
            .AXI4_idScoreboard_respID           (AW_AXI4_idScoreboard_respID[m])
        );

        syncFifo_fwft #(
            .DATA_W                             (AXI4_SLAVE_ID_W),
            .DEPTH                              (16)
        ) u_masterW_syncFifo_fwft (
            .clk                                (clk),
            .rst_n                              (rst_n),
            .fifo_inValid                       (masterW_fifo_inValid[m]),
            .fifo_inReady                       (masterW_fifo_inReady[m]),
            .fifo_inData                        (masterW_fifo_inData[m]),
            .fifo_outValid                      (masterW_fifo_outValid[m]),
            .fifo_outReady                      (masterW_fifo_outReady[m]),
            .fifo_outData                       (masterW_fifo_outData[m]),
            .fifo_count                         ()
        );

        AXI4_rrArbiter u_B_AXI4_rrArbiter (
            .clk                                (clk),
            .rst_n                              (rst_n),
            .AXI4_rrArbiter_req                 (B_AXI4_rrArbiter_req[m]),
            .AXI4_rrArbiter_ready               (B_AXI4_rrArbiter_ready[m]),
            .AXI4_rrArbiter_grantValid          (B_AXI4_rrArbiter_grantValid[m]),
            .AXI4_rrArbiter_grant               (B_AXI4_rrArbiter_grant[m]),
            .AXI4_rrArbiter_grantId             (B_AXI4_rrArbiter_grantId[m])
        );
    end
endgenerate

//------------------------------------------------------------------------------
// 2. 从机侧例化（每从机 3 个：读 1 + 写 2，含末尾 Default Slave 槽位）
//------------------------------------------------------------------------------
generate
    for (genvar s = 0; s < AXI4_TOTAL_SLAVES; s++) begin : gen_inst_slave
        AXI4_qosArbiter u_AR_AXI4_qosArbiter (
            .clk                                (clk),
            .rst_n                              (rst_n),
            .AXI4_qosArbiter_req                (AR_AXI4_qosArbiter_req[s]),
            .AXI4_qosArbiter_qos                (AR_AXI4_qosArbiter_qos[s]),
            .AXI4_qosArbiter_ready              (AR_AXI4_qosArbiter_ready[s]),
            .AXI4_qosArbiter_grantValid         (AR_AXI4_qosArbiter_grantValid[s]),
            .AXI4_qosArbiter_grant              (AR_AXI4_qosArbiter_grant[s]),
            .AXI4_qosArbiter_grantId            (AR_AXI4_qosArbiter_grantId[s])
        );

        AXI4_qosArbiter u_AW_AXI4_qosArbiter (
            .clk                                (clk),
            .rst_n                              (rst_n),
            .AXI4_qosArbiter_req                (AW_AXI4_qosArbiter_req[s]),
            .AXI4_qosArbiter_qos                (AW_AXI4_qosArbiter_qos[s]),
            .AXI4_qosArbiter_ready              (AW_AXI4_qosArbiter_ready[s]),
            .AXI4_qosArbiter_grantValid         (AW_AXI4_qosArbiter_grantValid[s]),
            .AXI4_qosArbiter_grant              (AW_AXI4_qosArbiter_grant[s]),
            .AXI4_qosArbiter_grantId            (AW_AXI4_qosArbiter_grantId[s])
        );

        syncFifo_fwft #(
            .DATA_W                             (AXI4_MASTER_ID_W),
            .DEPTH                              (16)
        ) u_slaveW_syncFifo_fwft (
            .clk                                (clk),
            .rst_n                              (rst_n),
            .fifo_inValid                       (slaveW_fifo_inValid[s]),
            .fifo_inReady                       (slaveW_fifo_inReady[s]),
            .fifo_inData                        (slaveW_fifo_inData[s]),
            .fifo_outValid                      (slaveW_fifo_outValid[s]),
            .fifo_outReady                      (slaveW_fifo_outReady[s]),
            .fifo_outData                       (slaveW_fifo_outData[s]),
            .fifo_count                         ()
        );
    end
endgenerate

//------------------------------------------------------------------------------
// 3. 全局单例：内置默认从机（固定挂接末尾槽位 AXI4_DEFAULT_SLAVE_ID）
//------------------------------------------------------------------------------
AXI4_slave_default #(
    .ID_W                                       (AXI4_ID_W),
    .DATA_W                                     (AXI4_DATA_W)
) u_AXI4_slave_default (
    .clk                                        (clk),
    .rst_n                                      (rst_n),

    .AXI4_defaultSlave_AWID                     (intSlave_AW     [AXI4_DEFAULT_SLAVE_ID].id),
    .AXI4_defaultSlave_AWVALID                  (intSlave_AWVALID[AXI4_DEFAULT_SLAVE_ID]),
    .AXI4_defaultSlave_AWREADY                  (intSlave_AWREADY[AXI4_DEFAULT_SLAVE_ID]),

    .AXI4_defaultSlave_WLAST                    (intSlave_W      [AXI4_DEFAULT_SLAVE_ID].last),
    .AXI4_defaultSlave_WVALID                   (intSlave_WVALID [AXI4_DEFAULT_SLAVE_ID]),
    .AXI4_defaultSlave_WREADY                   (intSlave_WREADY [AXI4_DEFAULT_SLAVE_ID]),

    .AXI4_defaultSlave_BID                      (intSlave_B      [AXI4_DEFAULT_SLAVE_ID].id),
    .AXI4_defaultSlave_BRESP                    (intSlave_B      [AXI4_DEFAULT_SLAVE_ID].resp),
    .AXI4_defaultSlave_BVALID                   (intSlave_BVALID [AXI4_DEFAULT_SLAVE_ID]),
    .AXI4_defaultSlave_BREADY                   (intSlave_BREADY [AXI4_DEFAULT_SLAVE_ID]),

    .AXI4_defaultSlave_ARID                     (intSlave_AR     [AXI4_DEFAULT_SLAVE_ID].id),
    .AXI4_defaultSlave_ARLEN                    (intSlave_AR     [AXI4_DEFAULT_SLAVE_ID].len),
    .AXI4_defaultSlave_ARVALID                  (intSlave_ARVALID[AXI4_DEFAULT_SLAVE_ID]),
    .AXI4_defaultSlave_ARREADY                  (intSlave_ARREADY[AXI4_DEFAULT_SLAVE_ID]),

    .AXI4_defaultSlave_RID                      (intSlave_R      [AXI4_DEFAULT_SLAVE_ID].id),
    .AXI4_defaultSlave_RDATA                    (intSlave_R      [AXI4_DEFAULT_SLAVE_ID].data),
    .AXI4_defaultSlave_RRESP                    (intSlave_R      [AXI4_DEFAULT_SLAVE_ID].resp),
    .AXI4_defaultSlave_RLAST                    (intSlave_R      [AXI4_DEFAULT_SLAVE_ID].last),
    .AXI4_defaultSlave_RVALID                   (intSlave_RVALID [AXI4_DEFAULT_SLAVE_ID]),
    .AXI4_defaultSlave_RREADY                   (intSlave_RREADY [AXI4_DEFAULT_SLAVE_ID])
);

//==============================================================================
// 四、仿真防呆检查（综合自动跳过）：校验 ID 位宽配置与主机发单 ID 合法性
//==============================================================================
// synthesis translate_off
initial begin
    if (AXI4_LOCAL_ID_W < 1) begin
        $fatal(1, "[AXI4_crossbar_top] AXI4_ID_W(%0d) is too small for %0d masters! Increase AXI4_ID_W in AXI4_common_pkg.sv.",
               AXI4_ID_W, AXI4_NUM_MASTERS);
    end
end

always @(posedge clk) begin
    if (rst_n) begin
        for (int m = 0; m < AXI4_NUM_MASTERS; m++) begin
            if (AXI4_xbarMaster_ARVALID[m] && (AXI4_xbarMaster_AR[m].id[AXI4_ID_W-1 -: AXI4_MASTER_ID_W] != '0)) begin
                $error("[AXI4_crossbar_top] Master[%0d] AR.id=0x%0h exceeds local ID width (%0d bits)!",
                       m, AXI4_xbarMaster_AR[m].id, AXI4_LOCAL_ID_W);
            end
            if (AXI4_xbarMaster_AWVALID[m] && (AXI4_xbarMaster_AW[m].id[AXI4_ID_W-1 -: AXI4_MASTER_ID_W] != '0)) begin
                $error("[AXI4_crossbar_top] Master[%0d] AW.id=0x%0h exceeds local ID width (%0d bits)!",
                       m, AXI4_xbarMaster_AW[m].id, AXI4_LOCAL_ID_W);
            end
        end
    end
end
// synthesis translate_on

endmodule
