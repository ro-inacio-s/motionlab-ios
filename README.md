# MotionLab

App de iPhone que analisa o seu golpe de tênis a partir de um vídeo em câmera lenta. Ele roda inteiro no aparelho, sem servidor.

Você grava (ou importa) um vídeo, e o app:

1. Detecta o corpo em todos os quadros com o detector de pose da Apple (Vision).
2. Limpa o sinal: descarta pontos de baixa confiança, remove erros de rastreamento, preenche falhas curtas e suaviza com um filtro Butterworth de fase zero. É o mesmo tratamento do [Sports2D](https://github.com/davidpagnon/Sports2D).
3. Converte pixels em metros pela sua altura, com uma escala única para o vídeo inteiro.
4. Separa sozinho todos os golpes do vídeo e reconhece o braço que bate, inclusive se você for canhoto.
5. Calcula, para cada golpe:
   - velocidade do punho;
   - tempo de aceleração;
   - ângulo do cotovelo no contato;
   - ponto de contato à frente do corpo;
   - flexão do joelho;
   - rotação dos ombros (estimativa 2D);
   - ordem da cadeia cinética (quadril → ombro → cotovelo → punho).
6. Resume a sessão: médias, consistência entre os golpes e um relatório em PDF ou CSV.
7. Compara o seu golpe com o de um profissional usando DTW, como faz o [RallyMax](https://github.com/JP14939/rallymax). A comparação dá uma nota de 0 a 100 e mostra os dois esqueletos sincronizados.
8. Mostra a sua evolução de uma sessão para outra.

## Como instalar no iPhone (sem App Store)

Cada vez que o código muda no GitHub, um Mac na nuvem compila o app (GitHub Actions). O arquivo `MotionLab.ipa` sai **sem assinatura**, e o 3uTools assina com o seu Apple ID na hora de instalar.

1. Abra a página **Releases** deste repositório e baixe o `MotionLab.ipa` mais recente.
2. Ligue o iPhone no PC e abra o 3uTools.
3. Vá em **Caixa de ferramentas (Toolbox) → Assinatura IPA (IPA Signature)**.
4. Adicione o `MotionLab.ipa`.
5. Escolha **Apple ID** e entre com o seu Apple ID. Com o iPhone conectado, o 3uTools lê o UDID sozinho.
6. Clique em **Assinar** e depois instale o app assinado pelo 3uTools.
7. Libere o app no iPhone:
   - Em **Ajustes → Geral → VPN e Gerenciamento de Dispositivos**, toque no seu Apple ID e em **Confiar**.
   - Se o iPhone pedir, ative **Ajustes → Privacidade e Segurança → Modo de Desenvolvedor** e reinicie.

Com um Apple ID gratuito, **o app para de abrir depois de 7 dias**. Para voltar a usar, repita os passos 3 a 6. As suas sessões ficam salvas, porque reinstalar por cima mantém os dados.

## Como filmar

- **Câmera:** use um tripé na altura do quadril, a 5–8 m, **de lado** para você. Use sempre o mesmo ângulo.
- **Enquadramento:** celular na horizontal, com o corpo inteiro no quadro e boa luz.
- **Velocidade:** grave **pelo app a 240 fps**. Vídeos importados de 30 fps funcionam, mas medem pior.
- **Sessão:** uma série por sessão, por exemplo 10 forehands. O app separa os golpes sozinho.

## Limites

- Uma câmera mede em 2D. Só o movimento que acontece no plano da câmera é medido com precisão.
- A velocidade medida é a do punho. A cabeça da raquete costuma ser 2 a 3 vezes mais rápida.
- O contato é estimado pelo pico de velocidade do punho, não pela bola.

## Estrutura

```
MotionCore/   Análise em Swift puro, sem iOS: sinal, golpes, métricas, DTW.
              Pode ser reaproveitado para outros esportes (boxe).
App/          App SwiftUI: câmera de 240 fps, Vision, telas, SwiftData.
project.yml   Projeto do Xcode gerado pelo XcodeGen.
.github/      Compilação na nuvem que gera o .ipa.
```

Os testes do `MotionCore` rodam no GitHub Actions (`swift test`) antes de cada compilação.
