# BloodML

![BloodML: microGPT in Blood and Metal, one GPU dispatch per completion on Apple Silicon](assets/bloodml-card.png)

**Can a tiny transformer generate a whole completion in one GPU dispatch?** BloodML tests that idea with [Blood](https://github.com/anomalyco/blood) and Metal on Apple Silicon. It serves a 4,192-parameter FP32 name generator based on [microGPT-Blood](https://github.com/vixhal-baraiya/microgpt-blood). Give it `mar` and it returns `ian`.

> [!NOTE]
> This repo is an experiment overview. It does not include the source, weights, or raw benchmark data.

## Inside the experiment

1. Load the weights and build the Metal pipeline before the server listens. Reuse the command queue across requests.
2. For a nonzero token budget, run greedy decoding inside one Metal dispatch. Return the entire suffix with one readback.
3. Serve the result over local HTTP. The runtime uses Metal directly, without Apple MLX or a CPU fallback.

## What we measured

Apple M5 Pro, same FP32 checkpoint, five prompts, and 4,000 timed completions per path. A separate Qwen conversion ran in the background.

| Path | Median | p95 |
| --- | ---: | ---: |
| BloodML, direct | **0.331 ms** | **6.312 ms** |
| BloodML, loopback HTTP | 0.515 ms | 6.522 ms |
| Apple MLX 0.31.2, compiled graph | 1.134 ms | 15.200 ms |
| Apple MLX 0.31.2, eager graph | 1.400 ms | 15.250 ms |

The difference came from multi-step completions. This MLX baseline reads logits back after each token. On one-step requests, compiled MLX had the lower median: **0.194 ms** vs **0.210 ms** for BloodML.

## Limits

BloodML runs one model with a 16-token context and greedy decoding. These results compare two implementations of microGPT, not MLX and Metal in general. We did not benchmark oMLX. BloodML is not a general tensor framework, a chat server, or a replacement for MLX or oMLX.
