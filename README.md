# BloodML

![BloodML: microGPT in Blood and Metal, one GPU dispatch per completion on Apple Silicon](assets/bloodml-card.png)

**Can a tiny transformer generate a whole completion in one GPU dispatch?** BloodML tests that idea with [Blood](https://github.com/anomalyco/blood) and Metal on Apple Silicon. It serves a 4,192-parameter FP32 name generator based on [microGPT-Blood](https://github.com/vixhal-baraiya/microgpt-blood). Give it `mar` and it returns `ian`.

> [!NOTE]
> This is a local experiment, not production software. Use at your own risk. This repo includes the source and a script to generate the weights. It does not include the weights, training data, or raw benchmark data.

## Inside the experiment

1. Load the weights and build the Metal pipeline before the server listens. Reuse the command queue across requests.
2. For a nonzero token budget, run greedy decoding inside one Metal dispatch. Return the entire suffix with one readback.
3. Serve the result over local HTTP. The runtime uses Metal directly, without Apple MLX or a CPU fallback.

## Build and run

Use an Apple Silicon Mac with macOS 15 or later, Xcode Command Line Tools, Git, and [Blood 0.0.22](https://github.com/anomalyco/blood/releases/tag/v0.0.22). Put `blood` on `PATH` or set `BLOOD` to the absolute path of the executable.

From the BloodML repository root, clone the upstream trainer if you do not already have it. Set `UPSTREAM` if your checkout is in another location. The script uses pinned commit `4047c5838a7f32e91960b852d9f0c366e0990090`, trains the model locally, and generates the CPU reference fixture. Git ignores both generated files.

```sh
# Skip this clone if you already have the upstream checkout.
git clone https://github.com/vixhal-baraiya/microgpt-blood.git ../microgpt-blood

export BLOOD_TOOLCHAIN=local BLOOD_TOOLCHAIN_AUTO=0
export BLOOD_PKG_CACHE="${BLOOD_PKG_CACHE:-$PWD/.blood/pkgs}"
mkdir -p .blood
sh tools/regenerate-checkpoint.sh "${BLOOD:-blood}" "${UPSTREAM:-../microgpt-blood}"
"${BLOOD:-blood}" pkg fetch
"${BLOOD:-blood}" build bloodml.main --release -o .blood/microgpt-server
.blood/microgpt-server models/microgpt-fp32.bin 8080
```

In a second terminal:

```sh
curl --noproxy '*' --max-time 5 -fsS http://127.0.0.1:8080/v1/completions \
  -H 'Content-Type: application/json' \
  --data-binary '{"model":"microgpt","prompt":"mar","max_tokens":13}'
```

The server binds only to `127.0.0.1`. It provides `GET /v1/models` and a small subset of `POST /v1/completions`. It does not provide authentication or streaming. Do not expose it through a proxy or port forward.

To verify the build, generate the checkpoint first and use the same environment. The HTTP test requires `curl` and `jq`; pass it an unused port.

```sh
"${BLOOD:-blood}" check
MTL_DEBUG_LAYER=1 BLOOD_NO_VERDICT_CACHE=1 \
  "${BLOOD:-blood}" test --engine native --release
sh tools/test-http.sh "${BLOOD:-blood}" 18080
```

## What we measured

We measured an earlier BloodML build on an Apple M5 Pro. Both implementations used the same FP32 checkpoint and five prompts, with 4,000 timed completions per path. A separate Qwen conversion ran in the background.

| Path | Median | p95 |
| --- | ---: | ---: |
| BloodML, direct | **0.331 ms** | **6.312 ms** |
| BloodML, loopback HTTP | 0.515 ms | 6.522 ms |
| Apple MLX 0.31.2, compiled graph | 1.134 ms | 15.200 ms |
| Apple MLX 0.31.2, eager graph | 1.400 ms | 15.250 ms |

The difference came from multi-step completions. This MLX baseline reads logits back after each token. On one-step requests, compiled MLX had the lower median: **0.194 ms** vs **0.210 ms** for BloodML.

## Limits

BloodML runs one model with a 16-token context and greedy decoding. These results compare two implementations of microGPT, not MLX and Metal in general. We did not benchmark oMLX. BloodML is not a general tensor framework, a chat server, or a replacement for MLX or oMLX.

## License

BloodML uses the [MIT License](LICENSE). The software comes as is, without warranty. See the [upstream MIT notice](models/LICENSE.microgpt-blood) for microGPT-Blood.
