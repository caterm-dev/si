use crate::Result;
use crate::tensor::{Matrix, Weights, dot};

struct Linear {
    weights: Matrix,
    bias: Vec<f32>,
}

impl Linear {
    fn load(w: &mut Weights, name: &str, output: usize, input: usize) -> Result<Self> {
        Ok(Self {
            weights: w.matrix(&format!("{name}.weight"), output, input)?,
            bias: w.vector(&format!("{name}.bias"), output)?,
        })
    }

    fn prepare_half(&mut self) {
        self.weights.prepare_half();
    }

    fn run(&self, x: &Matrix) -> Matrix {
        let mut value = x.project(&self.weights);
        for row in value.values.chunks_exact_mut(value.cols) {
            for (x, bias) in row.iter_mut().zip(&self.bias) {
                *x += bias;
            }
        }
        value
    }
}

pub(crate) struct Norm {
    weights: Vec<f32>,
    bias: Vec<f32>,
}

impl Norm {
    #[cfg(test)]
    pub(crate) fn unit(width: usize) -> Self {
        Self {
            weights: vec![1.0; width],
            bias: vec![0.0; width],
        }
    }

    pub fn load(w: &mut Weights, name: &str, width: usize) -> Result<Self> {
        Ok(Self {
            weights: w.vector(&format!("{name}.weight"), width)?,
            bias: w.vector(&format!("{name}.bias"), width)?,
        })
    }

    pub fn run(&self, x: &Matrix) -> Matrix {
        let mut out = Matrix::zeros(x.rows, x.cols);
        for i in 0..x.rows {
            let row = x.row(i);
            let mean = row.iter().sum::<f32>() / x.cols as f32;
            let var = row.iter().map(|value| (value - mean).powi(2)).sum::<f32>() / x.cols as f32;
            let inverse = (var + 1e-5).sqrt().recip();
            for (j, value) in out.row_mut(i).iter_mut().enumerate() {
                *value = (row[j] - mean) * inverse * self.weights[j] + self.bias[j];
            }
        }
        out
    }
}

pub(crate) struct KeyValue {
    k: Matrix,
    v: Matrix,
}

#[derive(Clone, Copy)]
enum AttentionKeys<'a> {
    All,
    Causal,
    Ancestors(&'a [Vec<usize>]),
}

pub(crate) struct Attention {
    q: Linear,
    k: Linear,
    v: Linear,
    out: Linear,
    heads: usize,
}

impl Attention {
    fn load(w: &mut Weights, prefix: &str, width: usize, heads: usize, lm: bool) -> Result<Self> {
        let projection = if lm { "qkv.weight" } else { "in_proj_weight" };
        let bias = if lm { "qkv.bias" } else { "in_proj_bias" };
        let packed = w.matrix(&format!("{prefix}{projection}"), width * 3, width)?;
        let packed_bias = w.vector(&format!("{prefix}{bias}"), width * 3)?;
        let split = |i| Linear {
            weights: packed.select_rows(i * width..(i + 1) * width),
            bias: packed_bias[i * width..(i + 1) * width].to_vec(),
        };
        Ok(Self {
            q: split(0),
            k: split(1),
            v: split(2),
            out: Linear::load(
                w,
                &format!("{prefix}{}", if lm { "proj" } else { "out_proj" }),
                width,
                width,
            )?,
            heads,
        })
    }

    fn prepare_half(&mut self) {
        self.q.prepare_half();
        self.k.prepare_half();
        self.v.prepare_half();
        self.out.prepare_half();
    }

    pub fn key_values(&self, x: &Matrix) -> KeyValue {
        KeyValue {
            k: self.k.run(x),
            v: self.v.run(x),
        }
    }

    fn run(&self, query: &Matrix, kv: &KeyValue, mask: AttentionKeys<'_>) -> Matrix {
        let q = self.q.run(query);
        let width = q.cols / self.heads;
        let scale = (width as f32).sqrt().recip();
        let mut output = Matrix::zeros(q.rows, q.cols);
        let sequential: Vec<_> = (0..kv.k.rows).collect();
        let mut logits = vec![0.0; kv.k.rows];
        for i in 0..q.rows {
            let keys = match mask {
                AttentionKeys::All => &sequential[..],
                AttentionKeys::Causal => &sequential[..=i],
                AttentionKeys::Ancestors(paths) => &paths[i],
            };
            let scores = &mut logits[..keys.len()];
            for head in 0..self.heads {
                let range = head * width..(head + 1) * width;
                for (&j, score) in keys.iter().zip(scores.iter_mut()) {
                    *score = dot(&q.row(i)[range.clone()], &kv.k.row(j)[range.clone()]) * scale;
                }
                let max = scores.iter().copied().fold(f32::NEG_INFINITY, f32::max);
                let mut sum = 0.0;
                for score in &mut *scores {
                    *score = (*score - max).exp();
                    sum += *score;
                }
                let row = &mut output.row_mut(i)[range.clone()];
                for (&j, score) in keys.iter().zip(scores.iter()) {
                    let probability = *score / sum;
                    for (value, v) in row.iter_mut().zip(&kv.v.row(j)[range.clone()]) {
                        *value += probability * v;
                    }
                }
            }
        }
        self.out.run(&output)
    }
}

fn gelu(x: f32) -> f32 {
    // Portable approximation to erf (Abramowitz and Stegun 7.1.26).
    let z = x.abs() * std::f32::consts::FRAC_1_SQRT_2;
    let t = (1.0 + 0.3275911 * z).recip();
    let poly =
        ((((1.0614054 * t - 1.4531521) * t + 1.4214138) * t - 0.28449672) * t + 0.2548296) * t;
    let tail = poly * (-z * z).exp();
    x * 0.5 * if x < 0.0 { tail } else { 2.0 - tail }
}

#[derive(Clone, Copy, PartialEq)]
pub(crate) enum BlockKind {
    CharacterLm,
    #[cfg(feature = "pinyin-generation")]
    Encoder,
    #[cfg(feature = "pinyin-generation")]
    Decoder,
}

pub(crate) struct Block {
    norm1: Norm,
    attention: Attention,
    norm2: Norm,
    cross: Option<(Attention, Norm)>,
    fc: Linear,
    out: Linear,
    causal: bool,
}

impl Block {
    pub fn load(
        w: &mut Weights,
        name: &str,
        width: usize,
        heads: usize,
        hidden: usize,
        kind: BlockKind,
    ) -> Result<Self> {
        let lm = kind == BlockKind::CharacterLm;
        #[cfg(feature = "pinyin-generation")]
        let decoder = kind == BlockKind::Decoder;
        #[cfg(not(feature = "pinyin-generation"))]
        let decoder = false;
        Ok(Self {
            norm1: Norm::load(w, &format!("{name}.norm1"), width)?,
            attention: Attention::load(
                w,
                &format!("{name}.{}", if lm { "" } else { "self_attn." }),
                width,
                heads,
                lm,
            )?,
            norm2: Norm::load(
                w,
                &format!("{name}.norm{}", if decoder { 3 } else { 2 }),
                width,
            )?,
            cross: if decoder {
                Some((
                    Attention::load(w, &format!("{name}.multihead_attn."), width, heads, false)?,
                    Norm::load(w, &format!("{name}.norm2"), width)?,
                ))
            } else {
                None
            },
            fc: Linear::load(
                w,
                &format!("{name}.{}", if lm { "fc" } else { "linear1" }),
                hidden,
                width,
            )?,
            out: Linear::load(
                w,
                &format!("{name}.{}", if lm { "out" } else { "linear2" }),
                width,
                hidden,
            )?,
            #[cfg(feature = "pinyin-generation")]
            causal: kind != BlockKind::Encoder,
            #[cfg(not(feature = "pinyin-generation"))]
            causal: true,
        })
    }

    pub fn prepare_half(&mut self) {
        self.attention.prepare_half();
        self.fc.prepare_half();
        self.out.prepare_half();
    }

    #[cfg(feature = "pinyin-generation")]
    pub fn cross_key_values(&self, memory: &Matrix) -> KeyValue {
        self.cross
            .as_ref()
            .expect("decoder block")
            .0
            .key_values(memory)
    }

    pub fn run(&self, x: &mut Matrix, memory: Option<&KeyValue>) {
        let mask = if self.causal {
            AttentionKeys::Causal
        } else {
            AttentionKeys::All
        };
        self.apply(x, memory, mask);
    }

    pub fn run_prefixes(&self, x: &mut Matrix, ancestors: &[Vec<usize>]) {
        debug_assert!(self.causal && self.cross.is_none());
        self.apply(x, None, AttentionKeys::Ancestors(ancestors));
    }

    fn apply(&self, x: &mut Matrix, memory: Option<&KeyValue>, mask: AttentionKeys<'_>) {
        let relative = self.norm1.run(x);
        x.add(
            self.attention
                .run(&relative, &self.attention.key_values(&relative), mask),
        );
        if let Some((cross, norm)) = &self.cross {
            x.add(cross.run(
                &norm.run(x),
                memory.expect("decoder memory"),
                AttentionKeys::All,
            ));
        }
        let mut hidden = self.fc.run(&self.norm2.run(x));
        hidden.values.iter_mut().for_each(|x| *x = gelu(*x));
        x.add(self.out.run(&hidden));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn prefix_attention_matches_separate_causal_sequences() {
        let projection = || Linear {
            weights: Matrix {
                rows: 2,
                cols: 2,
                values: vec![0.75, 0.25, -0.25, 0.5],
                half: None,
            },
            bias: vec![0.2, -0.1],
        };
        let attention = Attention {
            q: projection(),
            k: projection(),
            v: projection(),
            out: projection(),
            heads: 1,
        };
        let input = Matrix {
            rows: 5,
            cols: 2,
            values: vec![1.0, -1.0, 0.0, 1.0, 1.0, 2.0, 2.0, 1.0, -1.0, 1.0],
            half: None,
        };
        let paths = vec![
            vec![0],
            vec![0, 1],
            vec![0, 1, 2],
            vec![0, 3],
            vec![0, 3, 4],
        ];
        let packed = attention.run(
            &input,
            &attention.key_values(&input),
            AttentionKeys::Ancestors(&paths),
        );
        for path in [paths[2].as_slice(), paths[4].as_slice()] {
            let sequence = input.select_rows(path.iter().copied());
            let single = attention.run(
                &sequence,
                &attention.key_values(&sequence),
                AttentionKeys::Causal,
            );
            for (i, &row) in path.iter().enumerate() {
                for (&a, &b) in single.row(i).iter().zip(packed.row(row)) {
                    assert!((a - b).abs() < 1e-6, "{a} vs {b}");
                }
            }
        }
    }
}
