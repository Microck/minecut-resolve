"""last.pt to model.onnx, with a check that both give the same scores."""
import sys, numpy as np, torch
from model import Spotter
net = Spotter(32).eval(); net.load_state_dict({k: v.float() if v.dtype.is_floating_point else v for k, v in torch.load(sys.argv[1], map_location="cpu").items()}) if sys.argv[1] != "random" else None
x = torch.rand(32, 3, 112, 112)
torch.onnx.export(net, x, sys.argv[2], input_names=["frames"], output_names=["action", "kind"], opset_version=17, dynamo=False)
import onnx, onnxruntime
onnx.checker.check_model(sys.argv[2])
a = onnxruntime.InferenceSession(sys.argv[2]).run(None, {"frames": x.numpy()})
print("largest difference", max(float(np.abs(p - q.detach().numpy()).max()) for p, q in zip(a, net(x))))
