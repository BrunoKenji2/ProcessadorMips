// Testbench do IRAM.v: confere a porta de escrita (usada pelo SWI no CPU.v)
// isolada da CPU, com o relogio do processador -- escrita na posedge, leitura
// na negedge.
//
//   iverilog -g2012 -o iram.vvp sim/tb_iram.v IRAM.v && vvp iram.vvp
//
// Roda num diretorio com um test.txt qualquer (o run.sh monta um por programa):
// o teste compara contra o proprio arquivo, nao contra um programa fixo.

`timescale 1ns / 1ps

module tb_iram;

  reg         clk = 1'b0;
  reg  [7:0]  raddr = 8'd0, waddr = 8'd0;
  reg  [31:0] data = 32'd0;
  reg         we = 1'b0;
  wire [31:0] q;

  IRAM iram_inst(raddr, waddr, data, we, clk, q);

  reg [31:0] arq [0:255];
  integer erros = 0;
  integer i;

  // Um ciclo do processador: posedge (escrita), negedge (leitura). O #1 no fim
  // deixa a atribuicao nao-bloqueante da negedge chegar ao q antes de conferir.
  task ciclo;
    begin
      #5 clk = 1'b1;
      #5 clk = 1'b0;
      #1;
    end
  endtask

  task confere(input [7:0] a, input [31:0] esperado, input [8*24-1:0] oque);
    begin
      raddr = a;
      ciclo;
      if (q !== esperado) begin
        $display("!! %0s: iram[%0d] = %h, esperado %h", oque, a, q, esperado);
        erros = erros + 1;
      end
    end
  endtask

  initial begin
    $readmemb("test.txt", arq);

    // 1. Com we=0 e igual a ROM: devolve o test.txt.
    for (i = 0; i < 8; i = i + 1) confere(i, arq[i], "carga do test.txt");

    // 2. Escreve na area de usuario e le de volta.
    for (i = 0; i < 4; i = i + 1) begin
      we = 1'b1; waddr = 128 + i; data = 32'hA0000000 + i;
      ciclo;
    end
    we = 1'b0;
    for (i = 0; i < 4; i = i + 1) confere(128 + i, 32'hA0000000 + i, "escrita em 128+");

    // 3. Escrever em 128+ nao tocou no SO em [0..127].
    for (i = 0; i < 8; i = i + 1) confere(i, arq[i], "SO intacto");

    // 4. Com we=0 nada e escrito, mesmo com endereco e dado mudando.
    waddr = 200; data = 32'hDEADBEEF;
    ciclo;
    confere(200, arq[200], "we=0 nao escreve");

    // 5. Escrita e leitura no mesmo ciclo, em enderecos diferentes: a leitura
    //    da negedge ve o valor antigo do endereco lido, a escrita da posedge vale.
    we = 1'b1; waddr = 140; data = 32'h12345678; raddr = 0;
    ciclo;
    we = 1'b0;
    if (q !== arq[0]) begin
      $display("!! leitura simultanea: iram[0] = %h, esperado %h", q, arq[0]);
      erros = erros + 1;
    end
    confere(140, 32'h12345678, "escrita simultanea");

    if (erros == 0) $display("OK: IRAM carrega o test.txt e a porta de escrita funciona");
    else            $display("FALHOU: %0d divergencias", erros);
    $finish;
  end

endmodule
