# BloodML: a microGPT experiment

BloodML tests whether a small trained transformer can run directly on Metal from [Blood](https://github.com/anomalyco/blood) and serve completions over local HTTP. It uses no Apple MLX dependency or CPU fallback.

The model is a 4,192-parameter FP32 name generator with a 16-token context, based on [microGPT-Blood](https://github.com/vixhal-baraiya/microgpt-blood). The experiment tested Metal command queue reuse and moving the full greedy decode loop into one GPU dispatch per completion.

This is not a general tensor framework, a chat server, or a replacement for MLX or oMLX. Results from this model do not predict performance on larger models.

This initial public repository contains the experiment overview only. Source code, model weights, and raw benchmark data are not included.
