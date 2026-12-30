"""导出 Open-Unmix umxhq（MIT, Stöter & Liutkus, Zenodo 3370489）为端侧 ONNX。

- 输入: 幅度谱 [1, 2, 2049, frames] (float32)，2049 = 4096/2+1，声道 2（立体声）
- 输出: 该目标 stem 的幅度谱估计 [1, 2, 2049, frames] (float32)（已乘模型 mask）
- 权重转 fp16 存储 + Cast 回转 fp32 计算（ONNX Runtime CPU 不支持 fp16 算子）
"""
import os
import sys

import numpy as np
import torch
import onnx
from onnx import helper, TensorProto
import onnxruntime as ort

ROOT = os.path.dirname(os.path.abspath(__file__))
WEIGHTS = os.path.join(ROOT, "weights")
OUT = os.path.join(ROOT, "onnx")
os.makedirs(OUT, exist_ok=True)

TARGETS = ["vocals", "drums", "bass", "other"]
NB_BINS = 4096 // 2 + 1
MAX_BIN = 1487  # bandwidth_to_max_bin(44100, 4096, 16000)
HIDDEN = 512


def build():
    from openunmix.model import OpenUnmix

    models = {}
    for t in TARGETS:
        m = OpenUnmix(nb_bins=NB_BINS, nb_channels=2, hidden_size=HIDDEN, max_bin=MAX_BIN)
        sd = torch.load(os.path.join(WEIGHTS, f"{t}.pth"), map_location="cpu", weights_only=False)
        m.load_state_dict(sd, strict=False)
        m.eval()
        models[t] = m
    return models


FRAMES = 431  # 固定帧数：T=431 → 抽样长度 (T-1)*1024 = 440320 (≈10s @44.1kHz)


def export_fp32(models):
    # 固定 frames 维度静态导出（dynamo/legacy 对 LSTM 动态序列长度支持不稳定，改用定长分块）
    x = torch.randn(1, 2, NB_BINS, FRAMES)
    paths = {}
    for t, m in models.items():
        p = os.path.join(OUT, f"umxhq_{t}_fp32.onnx")
        if os.path.exists(p):
            os.remove(p)
        torch.onnx.export(
            m,
            (x,),
            p,
            input_names=["spec"],
            output_names=["out"],
            opset_version=17,
            do_constant_folding=True,
            dynamo=False,
        )
        paths[t] = p
        print("exported", t, os.path.getsize(p) / 1e6, "MB")
    return paths


def fp16_weights(fp32_path, fp16_path):
    """把 float 初始化器改成 fp16 存储，并在使用处插入 Cast(to=float) 保持 fp32 计算。"""
    model = onnx.load(fp32_path)
    g = model.graph
    cast_nodes = []
    renamed = {}
    for init in g.initializer:
        if init.data_type == TensorProto.FLOAT:
            arr = onnx.numpy_helper.to_array(init)
            half = arr.astype(np.float16)
            orig_name = init.name
            new_name = orig_name + "_fp16"
            init.name = new_name
            init.data_type = TensorProto.FLOAT16
            init.ClearField("raw_data")
            init.raw_data = half.tobytes()
            cast_out = orig_name + "_f32"
            cast_nodes.append(
                helper.make_node("Cast", [new_name], [cast_out], to=TensorProto.FLOAT, name="cast_" + orig_name)
            )
            renamed[orig_name] = cast_out
    # redirect inputs
    for node in g.node:
        for i, inp in enumerate(node.input):
            if inp in renamed:
                node.input[i] = renamed[inp]
    # graph outputs referencing converted initializer (unlikely)
    for o in g.output:
        if o.name in renamed:
            o.name = renamed[o.name]
    # insert casts at front (topological: they only depend on initializers)
    for i, cn in enumerate(cast_nodes):
        g.node.insert(i, cn)
    onnx.checker.check_model(model)
    onnx.save(model, fp16_path)
    print("fp16 saved", fp16_path, os.path.getsize(fp16_path) / 1e6, "MB")


def validate(models):
    x = torch.randn(1, 2, NB_BINS, FRAMES)
    for t in TARGETS:
        with torch.no_grad():
            ref = models[t](x).numpy()
        p16 = os.path.join(OUT, f"umxhq_{t}.onnx")
        sess = ort.InferenceSession(p16, providers=["CPUExecutionProvider"])
        out = sess.run(None, {"spec": x.numpy()})[0]
        diff = np.abs(out - ref).max()
        print(f"validate {t}: max_abs_diff={diff:.6g} shape={out.shape} out_max={out.max():.4f}")
        assert out.shape == ref.shape
        assert diff < 2e-2, f"{t} diff too big: {diff}"


if __name__ == "__main__":
    models = build()
    if "--validate-only" not in sys.argv:
        export_fp32(models)
        for t in TARGETS:
            fp16_weights(os.path.join(OUT, f"umxhq_{t}_fp32.onnx"), os.path.join(OUT, f"umxhq_{t}.onnx"))
    validate(models)
    print("DONE")
