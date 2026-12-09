// Timer da preempcao (PLANO-SO.md, Marco 3).
//
// Conta as INSTRUCOES de programa executadas e zera sempre que o SO roda, entao
// cada entrada no programa ganha um quantum inteiro. O processador e monociclo:
// cada instrucao executa em exatamente um ciclo, entao contar instrucoes e
// contar ciclos de execucao. So nao conta o ciclo em que um INPUT/OUTPUT espera
// o KEY0 (`esperando_io`): ali nada executa, e o processo nao perde a vez
// enquanto a pessoa responde -- o aperto sempre vai para ele.
//
// `timer` sobe na instrucao que completa o quantum: ela termina normalmente e o
// ProgramCounter grava o EPC (pc seguinte), poe a CAUSA = 2 e salta para o $ra
// do SO. O HALT ganha do timer (ProgramCounter).
//
// QUANTUM rs (101000): o SO define o quantum (builtin definirQuantum). 0 desliga
// a preempcao, que e como o processador liga. Ignorada fora do SO (o CPU.v so
// liga `quantum_we` em modo SO).
module Timer (
  input clk,
  input modo_usuario,          // a instrucao corrente e de programa
  input esperando_io,          // INPUT/OUTPUT parado esperando o KEY0 (ProgramCounter)
  input quantum_we,            // QUANTUM rs executando no SO
  input [15:0] quantum_novo,   // rs[15:0] da instrucao QUANTUM
  output timer                 // o quantum do programa acabou neste ciclo
);
  // 1. Quantum: quantas instrucoes o programa roda por vez.
  //    Quem escreve: o SO, com QUANTUM rs. Fica igual ate o SO mudar.
  reg [15:0] quantum = 16'd0;   // 0 = sem preempcao (como o processador liga)

  always @(posedge clk)
    if (quantum_we)
      quantum <= quantum_novo;

  // 2. Contador: quantas instrucoes o programa ja executou nesta entrada.
  //    Quem escreve: a execucao, a todo ciclo.
  reg [15:0] ciclos_prog = 16'd0;

  always @(posedge clk)
    if (!modo_usuario)
      ciclos_prog <= 16'd0;                  // SO rodando: zera para a proxima entrada
    else if (!esperando_io)
      ciclos_prog <= ciclos_prog + 16'd1;    // o programa executou uma instrucao
    // esperando o KEY0: nada executou, o valor fica

  // 3. Disparo: esta instrucao e a ultima do quantum.
  //    Na 1a instrucao o contador vale 0, entao a q-esima e a que tem q-1.
  assign timer = modo_usuario              // e instrucao de programa
              && (quantum != 16'd0)        // a preempcao esta ligada
              && !esperando_io             // a instrucao executa neste ciclo
              && (ciclos_prog == quantum - 16'd1);
endmodule
