"""Bidirectional pre-norm encoder with one independent binary classification logit."""

import torch
from torch import nn
from torch.nn import functional as F

from llm.pinyin_to_text.tokenizer import PAD


class Block(nn.Module):
    def __init__(self, config):
        super().__init__()
        width = config["width"]
        self.heads = config["heads"]
        self.norm1 = nn.LayerNorm(width)
        self.qkv = nn.Linear(width, width * 3)
        self.proj = nn.Linear(width, width)
        self.norm2 = nn.LayerNorm(width)
        self.fc = nn.Linear(width, config["feedforward"])
        self.out = nn.Linear(config["feedforward"], width)
        self.dropout = nn.Dropout(config["dropout"])

    def forward(self, x, valid):
        batch, length, width = x.shape
        q, k, v = (part.reshape(batch, length, self.heads, width // self.heads).transpose(1, 2)
                   for part in self.qkv(self.norm1(x)).chunk(3, dim=-1))
        # True entries participate in SDPA. Padding keys must never influence CLS.
        y = F.scaled_dot_product_attention(q, k, v, attn_mask=valid[:, None, None, :],
                                          dropout_p=self.dropout.p if self.training else 0.0)
        x = x + self.dropout(self.proj(y.transpose(1, 2).reshape(batch, length, width)))
        return x + self.dropout(self.out(F.gelu(self.fc(self.norm2(x)))))


class Encoder(nn.Module):
    def __init__(self, config):
        super().__init__()
        self.config = dict(config)
        width = config["width"]
        self.embedding = nn.Embedding(config["vocab_size"], width, padding_idx=PAD)
        self.positions = nn.Embedding(config["max_tokens"], width)
        self.segments = nn.Embedding(2, width)
        self.blocks = nn.ModuleList(Block(config) for _ in range(config["layers"]))
        self.norm = nn.LayerNorm(width)
        self.dropout = nn.Dropout(config["dropout"])

    def encode(self, tokens, segments):
        if tokens.ndim != 2 or tokens.shape != segments.shape or not 1 <= tokens.shape[1] <= self.config["max_tokens"]:
            raise ValueError("Invalid classifier batch shape or token budget")
        valid = tokens.ne(PAD)
        positions = torch.arange(tokens.shape[1], device=tokens.device)
        x = self.dropout(self.embedding(tokens) + self.positions(positions) + self.segments(segments))
        for block in self.blocks:
            x = block(x, valid)
        return self.norm(x)


class AcceptabilityModel(Encoder):
    def __init__(self, config):
        super().__init__(config)
        self.head = nn.Sequential(nn.Linear(config["width"], config["head_width"]), nn.GELU(),
                                  nn.Dropout(config["dropout"]), nn.Linear(config["head_width"], 1))

    def forward(self, tokens, segments):
        return self.head(self.encode(tokens, segments)[:, 0]).squeeze(-1)


class EditDetectionModel(Encoder):
    def __init__(self, config):
        super().__init__(config)
        self.edit_head = nn.Sequential(nn.Linear(config["width"], config["head_width"]), nn.GELU(),
                                       nn.Dropout(config["dropout"]), nn.Linear(config["head_width"], 1))

    def forward(self, tokens, segments):
        return self.edit_head(self.encode(tokens, segments)).squeeze(-1)


def parameter_report(config):
    with torch.device("meta"):
        count = sum(parameter.numel() for parameter in AcceptabilityModel(config).parameters())
    return {"parameters": count, "fp16_weight_bytes": count * 2, "fp32_weight_bytes": count * 4,
            "note": "Weight arithmetic only; runtime tensors and latency are not measured."}
