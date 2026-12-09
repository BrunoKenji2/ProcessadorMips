// Testbench do HD.v: le o hd.txt do diretorio de trabalho pela porta do modulo
// (endereco -> posedge -> q), percorre os slots como o SO fara e confere
// cada palavra contra uma copia lida direto do arquivo.
//
//   python gera_hd.py areaTriangulo volume
//   iverilog -g2012 -o hd.vvp sim/tb_hd.v HD.v && vvp hd.vvp

`timescale 1ns / 1ps

module tb_hd;

  localparam PALAVRAS = 2048, SLOT = 128;   // HD.v: ADDR_WIDTH=11; SLOT do gera_hd.py

  reg         clk  = 1'b0;
  reg  [10:0] addr = 11'd0;
  wire [31:0] q;

  HD hd_inst(addr, clk, q);

  reg [31:0] arq [0:PALAVRAS-1];
  integer erros = 0;
  integer p, base, tam, i;

  // Le uma palavra como o processador vai ler: endereco estavel, posedge, dado.
  task le(input [10:0] a, output [31:0] d);
    begin
      addr = a;
      #5 clk = 1'b1;
      #5 clk = 1'b0;
      d = q;
      if (d !== arq[a]) begin
        $display("!! hd[%0d] = %b, arquivo = %b", a, d, arq[a]);
        erros = erros + 1;
      end
    end
  endtask

  reg [31:0] w;

  initial begin
    $readmemb("hd.txt", arq);

    // Slot p em p*SLOT; a primeira palavra e o tamanho, 0 = fim da lista.
    tam = 1;
    for (p = 0; p < PALAVRAS / SLOT && tam != 0; p = p + 1) begin
      base = p * SLOT;
      le(base, w); tam = w;
      if (tam != 0) begin
        for (i = 0; i < tam; i = i + 1) le(base + 1 + i, w);
        $display("  [%0d] slot %0d, %0d instrucoes, ultima opcode %b",
                 p, base, tam, w[31:26]);
      end
    end
    // As palavras fora dos programas tem de ser 0, nao X.
    for (i = 0; i < PALAVRAS; i = i + 1) le(i, w);

    if (erros == 0) $display("OK: HD.v devolve o hd.txt palavra por palavra");
    else            $display("FALHOU: %0d divergencias", erros);
    $finish;
  end

endmodule
