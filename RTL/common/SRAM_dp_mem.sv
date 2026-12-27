//==============================================================================
// Module  : SRAM_dp_mem
// Author  : FeelinGood
// Date    : 2026-12-26
// Function: 纯存储体内核 —— 伪双口同步 SRAM（1 拍同步读延迟，支持按字节写掩码）
//           - 与 AXI4 总线协议完全解耦；上板时可直接替换为 Vivado/高云/安路 BRAM IP
//           - 写端口：SRAM_wrEn=1 时在时钟上升沿按 SRAM_wrStrb 逐字节写入
//           - 读端口：SRAM_rdEn=1 时在时钟上升沿锁存读出数据（下 1 拍出现在 SRAM_rdData）
//==============================================================================
module SRAM_dp_mem #(
    parameter int DATA_W = 32,
    parameter int ADDR_W = 10   // 字地址位宽：10 -> 1024 字（DATA_W=32 时共 4 KB）
) (
    input  logic                  clk,

    // 写端口
    input  logic                  SRAM_wrEn,
    input  logic [(DATA_W/8)-1:0] SRAM_wrStrb,
    input  logic [ADDR_W-1:0]     SRAM_wrAddr,
    input  logic [DATA_W-1:0]     SRAM_wrData,

    // 读端口（1 拍同步读延迟）
    input  logic                  SRAM_rdEn,
    input  logic [ADDR_W-1:0]     SRAM_rdAddr,
    output logic [DATA_W-1:0]     SRAM_rdData
);

localparam int STRB_W = DATA_W / 8;
localparam int DEPTH  = 1 << ADDR_W;

// 二维打包数组存储体：支持按字节选通写入，FPGA 综合器可直接推断为 Block RAM
logic [STRB_W-1:0][7:0] mem [0:DEPTH-1];

// 写端口：按字节掩码写入
always_ff @(posedge clk) begin
    if (SRAM_wrEn) begin
        for (int b = 0; b < STRB_W; b++) begin
            if (SRAM_wrStrb[b]) begin
                mem[SRAM_wrAddr][b] <= SRAM_wrData[b*8 +: 8];
            end
        end
    end
end

// 读端口：1 拍同步读出
always_ff @(posedge clk) begin
    if (SRAM_rdEn) begin
        SRAM_rdData <= mem[SRAM_rdAddr];
    end
end

endmodule
