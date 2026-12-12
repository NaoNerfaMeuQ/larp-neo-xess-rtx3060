# LarpCity Neo (t5) + Intel XeSS Frame Generation — pacote pronto (não oficial)

Pacote completo no mesmo formato das builds oficiais do Neo, **sem os arquivos do jogo**, com o **Intel XeSS-FG** como gerador de quadros.
Não é oficial nem apoiado por LarpCity ou pela Intel. Builds oficiais: <https://github.com/larpcity/larpcity-neo>. Licença GPL-3.0.

Feito e testado em: Dell G15, RTX 3060 Laptop **6 GB**, 16 GB de RAM, 1080p. Uma pessoa, uma cena: resultados ainda **pendentes de mais testes**.

## Para rodar
1. Baixe o repositório (**Code → Download ZIP**) e extraia em uma **pasta nova** (não por cima de uma pasta Larp).
2. Rode **`configure.cmd`** e informe a pasta do jogo (a que tem `game_scarlett_master.exe`). Ele grava `game-dir.txt`.
3. Rode **`series-s.cmd`** (o jogo vê um Xbox Series S; para Series X use `series-x.cmd`).
   A primeira abertura recompila os shaders e demora; as seguintes são normais.
4. No jogo, **F10**: *Frame generator = xess*, frame generation **2x**, e **reinicie o jogo**. **F9** mostra o painel de desempenho.

## LarpBench: benchmark com menu dentro do jogo (`bench/`)
Menu **F4** para medir o desempenho de forma repetível: fixa horário e clima, toca rotas de câmera e grava VRAM, temperatura,
clock e carga da GPU por cena (o FPS vem do log do Neo, com `bench-fps.ps1`). **Só mede**: não altera densidade, LOD nem
qualidade. Opções (horário, clima, velocidade da rota, warm-up) ficam em `mods\LarpBench.ini`. As 6 rotas padrão vêm junto.
Manual em [`bench/README.md`](bench/README.md); DLL pronta na aba Releases (`bench-v0.1.0`). Build 1.0.2.1 do jogo apenas.

## Para testar de forma justa
- Mesmo lugar, mesma duração. **F8** inicia o cronômetro (aparece no painel F9), **F7** para.
- Ao fechar, `series-s.cmd` mostra o resumo; `resumo.cmd` mostra de novo (`logs\resumo.txt`).
- **`liberar-ram.cmd`**: antes de abrir, lista os programas que usam RAM (inclusive em segundo plano) e deixa **você** escolher quais fechar. Não fecha nada sem confirmação.
- **`wsmap.cmd`**: com o jogo aberto, mostra quanto da memória do jogo está de fato na RAM (só consulta o Windows).
- Ajustes (fps alvo, orçamento de texturas, modo gráfico) em `options.ini`. Os valores vêm ajustados para 6 GB de VRAM.

## O que é este build
`neo-t5` oficial + `patches/` (código fonte aqui mesmo):

| Patch | O que faz |
|---|---|
| `0009-xess-fg-even-pacing` | XeSS-FG + XeLL como gerador de quadros; `LARP_EVEN_PACING` (ligado pelo `series-s.cmd`) |
| `0010-session-watch` | log da sessão (fps, VRAM, recusas), usado pelo resumo |
| `0012-fed-heap-direct` | **experimental, desligado**: `LARP_NEO_HEAP_DIRECT=1` |
| `0013-neo-stopwatch` | cronômetro F8/F7 |
| `cpp/0001-xess-menu` | opção `xess` no menu e nas variáveis |

Para recompilar: siga o README do `larpcity-neo` (tag `neo-t5`), copie `patches\rust\common\*.patch` para o mesmo caminho, acrescente `patches\rust\series.add` ao `patches\rust\series.release` e aplique `git apply patches\cpp\0001-xess-menu.patch`.

## Arquivos de terceiros incluídos, sem modificação
- `bin\xess\` — Intel XeSS (`libxess_fg.dll`, `libxell.dll`), idênticos aos de <https://github.com/intel/xess>, Intel Simplified Software License (`bin\xess\LICENSE.txt`).
- `bin\dlss\` (NVIDIA), `bin\fsr\` (AMD), `bin\D3D12\` (Microsoft), `SDL3`, runtimes do Visual C++ — os mesmos do pacote oficial do Neo t5.

## Segurança
Os scripts só leem o log do jogo e métricas da máquina; `liberar-ram` só encerra o que você escolher. Leia antes de rodar. Nada aqui exige exclusão no antivírus.
