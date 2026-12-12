# LarpBench: benchmark repetível para o Neo

Menu dentro do jogo para **medir** o desempenho do seu PC sempre da mesma forma. Ele toca rotas de câmera gravadas
(as mesmas para todo mundo), fixa horário e clima, e grava VRAM, temperatura, clock, potência e carga da GPU por cena.
O FPS vem do log do próprio Neo, cortado na janela de tempo de cada cena (script `bench-fps.ps1`).

**O LarpBench só mede.** Ele não muda densidade, LOD, distância de desenho nem qualidade: assim o resultado reflete as
*suas* configurações. Não é oficial, não é feito nem apoiado por LarpCity. Licença GPL-3.0-or-later.

> Só funciona na **build 1.0.2.1** do jogo (ele confere os bytes antes de instalar o gancho; em outra build fica desligado).
> Testado com Neo t5 e DLSS balanced em RTX 3060 Laptop 6 GB. Em outro PC, nos conte.

## Instalar
1. Compile (abaixo) ou pegue o `LarpBench.dll`.
2. Feche o jogo. Na pasta raiz do Neo (onde está `series-s.cmd`), rode `instalar-bench.cmd`. Ele copia o DLL e as rotas para `mods\`.
3. Abra o jogo normalmente, entre no mundo e aperte **F4**.

Para tirar: `remover-bench.cmd`.

## O menu (F4)
Setas **Cima/Baixo** escolhem, **Esquerda/Direita** mudam, **Enter** confirma, **F4** fecha. Com o menu aberto o jogo
**não recebe** essas teclas. Tudo que você muda fica salvo em `mods\LarpBench.ini`.

| Opção | O que faz | Valores |
|---|---|---|
| **Start benchmark** | Fecha o menu, espera o warm-up e toca as rotas em sequência. O painel some até o fim. **F4** interrompe. | |
| **Time of day** | Fixa a hora e **pausa o relógio** do jogo, para todas as rodadas terem a mesma luz. | Game default, 00:00 a 23:00 |
| **Weather** | Trava o clima. "Game default" deixa o jogo decidir (menos repetível). | Game default, Clear, Clouds, Overcast, Rain, Storm, Fog, Snow |
| **Route speed** | Quão rápido a câmera percorre a rota. Menor = mais fácil de acompanhar e rodada mais longa; **a rota é a mesma**, só o tempo muda. | 100%, 75%, 50%, 25% |
| **Warm-up** | Segundos de espera **antes da primeira cena**, para o jogo carregar a área. As outras cenas começam direto. | 5 a 30 s |
| **Close menu** | Fecha e salva. | |

Sons do próprio jogo avisam: abrir/fechar o menu, navegar e iniciar.
Para comparar duas rodadas, use **as mesmas** opções nas duas (hora, clima, velocidade, warm-up).

> Os nomes de clima são os padrões do jogo; se algum não mudar o céu na sua build, use "Game default".

## Rotas
Vêm 6 rotas padrão em `routes\` (`route-1.txt` a `route-6.txt`, cerca de 2 min cada na velocidade 100%; a 75% cada uma dura uns 2 min 40 s). O
`instalar-bench.cmd` copia para `mods\`. **Use as mesmas rotas** ao comparar PCs. Para trocar, edite ou substitua os arquivos.

Formato (texto, uma amostra por linha, uma cena por arquivo, lidos em ordem):

```
# t_ms x y z yaw_deg pitch_deg
0 -1487.326 -1622.130 11.806 -156.487 -16.596
```

`yaw_deg` é o ângulo no plano (0 = eixo +X, anti-horário), `pitch_deg` o ângulo vertical. O mod põe a câmera em primeira
pessoa e segue a rota com o jogador parado.

## Resultados
Ao fim, `mods\bench\bench-AAAAMMDD-HHMMSS.txt` (e `.csv`) traz, **por cena**: VRAM do jogo (média/máxima) e o orçamento,
temperatura máxima, clock médio/mínimo, potência e carga da GPU, com os horários locais de início e fim.

Para o FPS (o relatório não mede FPS), cruze com o log do Neo:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File bench-fps.ps1 -Report mods\bench\bench-AAAAMMDD-HHMMSS.txt -Log logs\play.log
```

Mostra, por cena, presents/s (médio e mínimo), o pior intervalo entre quadros e quantos passaram de 100 ms. Precisa da
geração de quadros ligada (é a linha que o Neo grava no log).

**Dicas:** feche outros programas, deixe o PC esfriar entre rodadas, não use o teclado durante a rodada e rode duas vezes
(a primeira pode compilar shaders). Diferenças de 3% ou menos entre rodadas estão dentro da variação normal.

## Compilar
Windows, Visual Studio Build Tools 2022 (C++), Rust. Em um prompt na pasta `bench\`:

```
build.cmd
```

Gera `target\release\LarpBench.dll`. (`build.cmd` usa o caminho padrão do Build Tools e `cargo +1.98.1`; ajuste se o seu for outro.)

## Como funciona (resumo)
- Acha a imagem do jogo na memória pelo tamanho/data do PE (no Neo ela não se chama `game_scarlett_master.exe`).
- Instala um gancho num comando de script do jogo e passa a rodar na thread de scripts; as natives são chamadas por hash.
- O menu é desenhado por um renderizador nativo no passo de HUD do jogo, então não depende de overlays nem de trocar o `dxgi.dll`.
- Mede VRAM pelo DXGI e GPU pelo NVML (se a placa for NVIDIA).
