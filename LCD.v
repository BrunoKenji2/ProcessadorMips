// LCD 16x2 da DE2-115 (controlador HD44780).
//
// O SO escolhe uma de 8 FRASES FIXAS e um NUMERO, que aparece no fim da linha 2
// (o programa k, por exemplo). Instrucao LCD rs, imm (100110, so no SO; builtin
// mostrarLcd(frase, numero)): imm = a frase, rs = o numero. Nao espera o KEY0.
//
// Depois do pedido o modulo escreve a tela sozinho, byte a byte, no clock de
// 50 MHz da placa (o LCD pede esperas de microssegundos), e a CPU segue em
// frente. Uma tela leva ~2 ms. Ideia do LCDController.v do processador-main.
module LCD #(parameter CLKS_POR_US = 50) (   // 50 MHz; a simulacao usa 1
	input             clk,        // clock da CPU (50 Hz)
	input             clock,      // 50 MHz da placa
	input             we,         // instrucao LCD neste ciclo
	input      [3:0]  frase_nova, // imm da instrucao
	input      [13:0] num_novo,   // rs da instrucao
	output reg [7:0]  lcd_data = 8'h00,
	output reg        lcd_rs   = 1'b0,   // 0 = comando, 1 = caractere
	output reg        lcd_en   = 1'b0,   // o LCD le os pinos na descida do E
	output            lcd_rw,
	output            lcd_on,
	output            lcd_blon
);

assign lcd_rw   = 1'b0;   // so escrevemos
assign lcd_on   = 1'b1;
assign lcd_blon = 1'b1;

// ---- 1. As frases fixas: 16 caracteres da linha 1, depois 16 da linha 2 ----
function [255:0] texto;
	input [3:0] f;
	case (f)
		//               "linha 1         linha 2         "
		4'd0:    texto = "SO MIPS   Modo? 0=seq 1=preempc ";
		4'd1:    texto = "Quantos progs?  de 1 a 10       ";
		4'd2:    texto = "Qual programa?  escolha n.      ";   // + numero (a escolha)
		4'd3:    texto = "Carregando do HDprograma        ";   // + numero (o slot k)
		4'd4:    texto = "Rodando         programa        ";   // + numero
		4'd5:    texto = "Timer: troca    tirou o prog    ";   // + numero
		4'd6:    texto = "Terminou        programa        ";   // + numero
		4'd7:    texto = "Fim da rodada   todos acabaram  ";
		default: texto = "                                ";
	endcase
endfunction

// ---- 2. O pedido: a instrucao guarda frase e numero (no clock da CPU) ----
// `pedido` inverte a cada instrucao LCD. O lado de 50 MHz ve a mudanca por dois
// flip-flops (sincronizador: sao dois clocks diferentes).
reg [3:0]  frase_cpu = 4'd0;
reg [13:0] num_cpu   = 14'd0;
reg        pedido    = 1'b0;

always @(posedge clk)
	if (we) begin
		frase_cpu <= frase_nova;
		num_cpu   <= num_novo;
		pedido    <= ~pedido;
	end

reg [1:0] pedido_sinc = 2'b00;
reg       atendido    = 1'b0;

always @(posedge clock)
	pedido_sinc <= {pedido_sinc[0], pedido};

wire novo = (pedido_sinc[1] != atendido);   // ha um pedido ainda nao escrito

// ---- 3. A tela: a frase, com o numero nas 4 ultimas posicoes da linha 2 ----
reg [3:0]  frase = 4'd0;    // copiados no inicio da escrita,
reg [13:0] num   = 14'd0;   // para a tela nunca misturar dois pedidos

wire [15:0] d;                          // o numero em decimal, 4 digitos
bcd bcd_lcd({18'd0, num}, d);

wire mil = d[15:12] != 4'd0;            // sem zeros a esquerda
wire cem = mil || d[11:8] != 4'd0;
wire dez = cem || d[7:4]  != 4'd0;

wire [31:0] numero = { mil ? {4'h3, d[15:12]} : " ",   // 8'h3X = o caractere do digito X
                       cem ? {4'h3, d[11:8]}  : " ",
                       dez ? {4'h3, d[7:4]}   : " ",
                             {4'h3, d[3:0]} };

wire [255:0] frase_txt  = texto(frase);
wire         com_numero = (frase >= 4'd2) && (frase <= 4'd6);
wire [255:0] tela       = com_numero ? {frase_txt[255:32], numero} : frase_txt;

// ---- 4. Os bytes, um por passo ----
//   0..6   inicializacao do LCD (uma vez, ao ligar)
//   7      comando 80: cursor na linha 1      8..23   os 16 caracteres dela
//   24     comando C0: cursor na linha 2      25..40  os 16 caracteres dela
reg  [5:0] passo = 6'd0;
wire [4:0] pos   = (passo < 6'd24) ? passo - 6'd8 : passo - 6'd9;   // 0..31 na tela

reg [7:0]  byte_passo;
reg        rs_passo;
reg [14:0] espera_us;   // quanto o LCD precisa depois deste byte

always @(*) begin
	rs_passo  = 1'b0;   // comando
	espera_us = 15'd50;
	case (passo)
		6'd0: begin byte_passo = 8'h30; espera_us = 15'd4100; end   // 8 bits, 3 vezes,
		6'd1: begin byte_passo = 8'h30; espera_us = 15'd100;  end   // como o manual
		6'd2:       byte_passo = 8'h30;                             // do HD44780 pede
		6'd3:       byte_passo = 8'h38;    // 8 bits, 2 linhas
		6'd4:       byte_passo = 8'h0C;    // tela ligada, sem cursor
		6'd5: begin byte_passo = 8'h01; espera_us = 15'd2000; end   // limpa a tela
		6'd6:       byte_passo = 8'h06;    // cursor anda para a direita
		6'd7:       byte_passo = 8'h80;    // linha 1
		6'd24:      byte_passo = 8'hC0;    // linha 2
		default: begin                     // um caractere da tela
			rs_passo   = 1'b1;
			byte_passo = tela[(31 - pos) * 8 +: 8];
		end
	endcase
end

// ---- 5. Escrever cada byte: pinos, pulso no E, espera o LCD ----
localparam PARADO = 2'd0, PREPARA = 2'd1, SOBE_E = 2'd2, DESCE_E = 2'd3;

reg [1:0]  estado   = PREPARA;                   // ao ligar: inicializa (passo 0),
reg [19:0] contador = 20 * 1000 * CLKS_POR_US;   // depois dos 20 ms que o LCD pede

always @(posedge clock) begin
	if (contador != 20'd0)
		contador <= contador - 20'd1;            // esperando
	else case (estado)
		PARADO:
			if (novo) begin                      // pedido novo: escreve a tela
				atendido <= pedido_sinc[1];
				frase    <= frase_cpu;
				num      <= num_cpu;
				passo    <= 6'd7;
				estado   <= PREPARA;
			end
		PREPARA: begin                           // o byte nos pinos
			lcd_rs   <= rs_passo;
			lcd_data <= byte_passo;
			contador <= CLKS_POR_US;             // 1 us
			estado   <= SOBE_E;
		end
		SOBE_E: begin                            // E em 1
			lcd_en   <= 1'b1;
			contador <= CLKS_POR_US;             // 1 us
			estado   <= DESCE_E;
		end
		DESCE_E: begin                           // E em 0: o LCD le o byte
			lcd_en   <= 1'b0;
			contador <= espera_us * CLKS_POR_US;
			if (passo == 6'd6 || passo == 6'd40)
				estado <= PARADO;                // fim da inicializacao ou da tela
			else begin
				passo  <= passo + 6'd1;
				estado <= PREPARA;
			end
		end
	endcase
end

endmodule
