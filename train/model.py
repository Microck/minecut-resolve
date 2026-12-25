"""Small video model: an ImageNet CNN with temporal shift, then dilated convolutions.

Input is the square around the crosshair at 20 frames per second. For every frame it
answers: did a block break, was one placed, and which block was it."""
import timm
import torch
from torch import nn

KIND_COUNT = 28


class Shift(nn.Module):
    """Lets each block see an eighth of its channels from the previous and next frame."""

    def __init__(self, inner, frames):
        super().__init__()
        self.inner, self.frames = inner, frames

    def forward(self, x):
        n, c, h, w = x.shape
        x = x.view(-1, self.frames, c, h, w)
        k = c // 8
        zero = x[:, :1] * 0  # joined rather than padded: the Rust runner has no 5-D Pad
        past = torch.cat([zero[:, :, :k], x[:, :-1, :k]], 1)
        future = torch.cat([x[:, 1:, k:2 * k], zero[:, :, k:2 * k]], 1)
        return self.inner(torch.cat([past, future, x[:, :, 2 * k:]], 2).reshape(n, c, h, w))


class Temporal(nn.Module):
    def __init__(self, width, dilation):
        super().__init__()
        self.net = nn.Sequential(nn.Conv1d(width, width, 3, padding=dilation, dilation=dilation), nn.GELU(), nn.Dropout(0.1), nn.Conv1d(width, width, 1))
        self.norm = nn.GroupNorm(1, width)

    def forward(self, x):
        return self.norm(x + self.net(x))


class Spotter(nn.Module):
    def __init__(self, frames=32, pretrained=False, backbone="regnety_004"):
        super().__init__()
        self.frames = frames
        self.net = timm.create_model(backbone, pretrained=pretrained, num_classes=0)
        for stage in (self.net.s1, self.net.s2, self.net.s3, self.net.s4):
            for block in stage.children():
                block.conv1 = Shift(block.conv1, frames)
        width = 256
        self.proj = nn.Conv1d(self.net.num_features, width, 1)
        self.temporal = nn.Sequential(*[Temporal(width, d) for d in (1, 2, 4, 1, 2)])
        self.action = nn.Conv1d(width, 2, 1)
        self.kind = nn.Conv1d(width, 2 * KIND_COUNT, 1)
        nn.init.constant_(self.action.bias, -4)
        self.register_buffer("mean", torch.tensor([0.485, 0.456, 0.406]).view(1, 3, 1, 1))
        self.register_buffer("std", torch.tensor([0.229, 0.224, 0.225]).view(1, 3, 1, 1))

    def forward(self, x):
        """x: (batch * frames, 3, 112, 112) in 0..1. Returns (batch, frames, 2) and (batch, frames, 2, kinds)."""
        z = self.net((x - self.mean) / self.std)
        z = z.view(-1, self.frames, z.shape[-1]).transpose(1, 2)
        z = self.temporal(self.proj(z))
        return self.action(z).transpose(1, 2), self.kind(z).transpose(1, 2).reshape(-1, self.frames, 2, KIND_COUNT)
