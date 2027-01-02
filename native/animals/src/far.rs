//! t70c 먼 산비탈의 풀과 덤불 무더기 자리. 땅 셰이더(terrain.gdshader)가 칠하는 얼룩과 같은 식으로
//! 골라 칠한 자리에 서 있게 한다. 64m 칸마다 MultiMesh buffer(자리 12칸 + 사용자 칸 4)를 돌려준다.
use godot::prelude::*;
use std::collections::BTreeMap;

const TILE: f32 = 64.0;
/// kind 값: 0 없음, 1 산등성이와 산허리의 마른 풀, 2 풀밭
const DENSITY: [f32; 3] = [0.0, 0.40, 0.15];

fn cell_hash(x: i32, y: i32) -> f32 {
    let mut h = (x as u32)
        .wrapping_mul(374761393)
        .wrapping_add((y as u32).wrapping_mul(668265263));
    h = (h ^ (h >> 13)).wrapping_mul(1274126177);
    h ^= h >> 16;
    (h & 65535) as f32 / 65535.0
}

fn vnoise(x: f32, y: f32) -> f32 {
    let (ix, iy) = (x.floor(), y.floor());
    let (mut fx, mut fy) = (x - ix, y - iy);
    fx = fx * fx * (3.0 - 2.0 * fx);
    fy = fy * fy * (3.0 - 2.0 * fy);
    let (cx, cy) = (ix as i32, iy as i32);
    let a = cell_hash(cx, cy) + (cell_hash(cx + 1, cy) - cell_hash(cx, cy)) * fx;
    let b = cell_hash(cx, cy + 1) + (cell_hash(cx + 1, cy + 1) - cell_hash(cx, cy + 1)) * fx;
    a + (b - a) * fy
}

fn smooth(a: f32, b: f32, x: f32) -> f32 {
    let t = ((x - a) / (b - a)).clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

/// 땅 셰이더의 덤불 얼룩 몫(4m 얼룩, 22m 얼룩, 포기)
fn cover(x: f32, z: f32, y: f32) -> (f32, f32, f32) {
    let tuft = vnoise(x * 0.85, z * 0.85);
    let bush = vnoise(x * 0.27 + 11.0, z * 0.27 + 11.0);
    let wide = vnoise(x * 0.045 + 5.0, z * 0.045 + 5.0);
    (bush * 0.45 + wide * 0.30 + tuft * 0.25 - 0.10 * smooth(40.0, 90.0, y), wide, tuft)
}

struct Rng(u64);

impl Rng {
    fn next(&mut self) -> f32 {
        // splitmix64
        self.0 = self.0.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        z ^= z >> 31;
        (z >> 40) as f32 / 16_777_216.0
    }
}

struct Clump {
    at: [f32; 3],
    yaw: f32,
    width: f32,
    height: f32,
    custom: [f32; 4],
}

/// heights, kind 는 n x n 꼭짓점 격자(x 가 먼저). 모두 합쳐 limit 개를 넘지 않게 고르게 덜어낸다
fn scatter(heights: &[f32], kind: &[u8], n: usize, step: f32, origin: (f32, f32), seed: u64, limit: usize) -> Vec<Clump> {
    let mut out = Vec::new();
    if n < 2 || heights.len() < n * n || kind.len() < n * n || step <= 0.0 {
        return out;
    }
    for iz in 0..n - 1 {
        for ix in 0..n - 1 {
            let i = iz * n + ix;
            let here = kind[i];
            if here == 0 || here > 2 {
                continue;
            }
            let mut rng = Rng(seed ^ (i as u64).wrapping_mul(0x2545_F491_4F6C_DD1D));
            let want = DENSITY[here as usize] * step * step;
            let count = want.floor() as usize + usize::from(rng.next() < want.fract());
            for _ in 0..count {
                let (u, v) = (rng.next(), rng.next());
                let x = origin.0 + (ix as f32 + u) * step;
                let z = origin.1 + (iz as f32 + v) * step;
                let near = (iz + usize::from(v >= 0.5)) * n + ix + usize::from(u >= 0.5);
                if kind[near] == 0 {
                    continue;
                }
                // 땅 메시와 같은 세모 나눔(a b c, b d c)
                let (a, b, c, d) = (heights[i], heights[i + 1], heights[i + n], heights[i + n + 1]);
                let y = if u + v <= 1.0 {
                    a + (b - a) * u + (c - a) * v
                } else {
                    d + (c - d) * (1.0 - u) + (b - d) * (1.0 - v)
                };
                let (share, wide, tuft) = cover(x, z, y);
                if rng.next() >= smooth(0.34, 0.54, share) {
                    continue;
                }
                // 그림 네 칸: 0 마른 풀, 1 억새, 2 낮은 덤불, 3 떨기나무
                let tone = wide * 0.45 + tuft * 0.55;
                let pick = rng.next();
                let shape: u8 = if here == 2 {
                    if pick < 0.75 { 0 } else { 1 }
                } else if tone < 0.42 {
                    if pick < 0.7 { 2 } else { 3 }
                } else if pick < 0.65 {
                    0
                } else {
                    1
                };
                let (w, h) = match shape {
                    0 => (0.8 + 0.5 * rng.next(), 0.35 + 0.25 * rng.next()),
                    1 => (0.9 + 0.5 * rng.next(), 0.65 + 0.40 * rng.next()),
                    2 => (1.1 + 0.9 * rng.next(), 0.35 + 0.20 * rng.next()),
                    _ => (1.0 + 0.8 * rng.next(), 0.70 + 0.40 * rng.next()),
                };
                out.push(Clump {
                    at: [x, y - 0.05, z],
                    yaw: rng.next() * std::f32::consts::TAU,
                    width: w,
                    height: h,
                    // (흩는 값, 그림 칸, 먼 곳에 남는가, 밝기)
                    custom: [rng.next(), f32::from(shape), f32::from(u8::from(rng.next() < 1.0 / 3.0)), rng.next()],
                });
            }
        }
    }
    if out.len() > limit {
        let keep = limit as f32 / out.len() as f32;
        let mut rng = Rng(seed ^ 0x70C);
        out.retain(|_| rng.next() < keep);
    }
    out
}

/// 칸마다 섞은 순서로 담는다(LOW 는 앞의 반만 그린다)
fn tiles(clumps: &[Clump], seed: u64) -> BTreeMap<(i32, i32), Vec<f32>> {
    let mut by_tile: BTreeMap<(i32, i32), Vec<usize>> = BTreeMap::new();
    for (i, c) in clumps.iter().enumerate() {
        let key = ((c.at[0] / TILE).floor() as i32, (c.at[2] / TILE).floor() as i32);
        by_tile.entry(key).or_default().push(i);
    }
    let mut rng = Rng(seed ^ 0x5817);
    by_tile
        .into_iter()
        .map(|(key, mut list)| {
            for i in (1..list.len()).rev() {
                list.swap(i, ((rng.next() * (i + 1) as f32) as usize).min(i));
            }
            let (cx, cz) = ((key.0 as f32 + 0.5) * TILE, (key.1 as f32 + 0.5) * TILE);
            let mut buf = Vec::with_capacity(list.len() * 16);
            for i in list {
                let c = &clumps[i];
                let (s, co) = c.yaw.sin_cos();
                // 3x4 행렬을 줄 먼저: 크기 (너비, 높이, 너비), y 축 둘레 회전
                buf.extend_from_slice(&[
                    co * c.width, 0.0, s * c.width, c.at[0] - cx,
                    0.0, c.height, 0.0, c.at[1],
                    -s * c.width, 0.0, co * c.width, c.at[2] - cz,
                ]);
                buf.extend_from_slice(&c.custom);
            }
            (key, buf)
        })
        .collect()
}

#[derive(GodotClass)]
#[class(init, base=RefCounted)]
pub struct BionFar {
    base: Base<RefCounted>,
}

#[godot_api]
impl BionFar {
    /// [[칸 가운데(Vector3), buffer(PackedFloat32Array)], ...]
    #[allow(clippy::too_many_arguments)]
    #[func]
    fn build(
        &self,
        heights: PackedFloat32Array,
        kind: PackedByteArray,
        n: i64,
        step_m: f64,
        origin: Vector2,
        seed: i64,
        limit: i64,
    ) -> VarArray {
        let clumps = scatter(
            heights.as_slice(),
            kind.as_slice(),
            n.max(0) as usize,
            step_m as f32,
            (origin.x, origin.y),
            seed as u64,
            limit.max(0) as usize,
        );
        let mut out = VarArray::new();
        for (key, buf) in tiles(&clumps, seed as u64) {
            let mut pair = VarArray::new();
            let center = Vector3::new((key.0 as f32 + 0.5) * TILE, 0.0, (key.1 as f32 + 0.5) * TILE);
            pair.push(&center.to_variant());
            pair.push(&PackedFloat32Array::from(buf.as_slice()).to_variant());
            out.push(&pair.to_variant());
        }
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn clumps_sit_on_ground_and_respect_kind_and_limit() {
        let n = 65;
        let heights: Vec<f32> = (0..n * n).map(|i| (i % n) as f32 * 0.5 + 10.0).collect();
        let mut kind = vec![1u8; n * n];
        for z in 0..n {
            for x in 0..10 {
                kind[z * n + x] = 0;
            }
        }
        let a = scatter(&heights, &kind, n, 4.0, (0.0, 0.0), 7, 1_000_000);
        assert!(!a.is_empty());
        let per_m2 = a.len() as f32 / (54.0 * 64.0 * 16.0);
        assert!((0.08..0.40).contains(&per_m2), "{per_m2}");
        for c in &a {
            assert!(c.at[0] >= 36.0);
            let ground = c.at[0] / 4.0 * 0.5 + 10.0;
            assert!((c.at[1] - (ground - 0.05)).abs() < 1e-3);
            assert!((0.8..=2.0).contains(&c.width) && (0.35..=1.1).contains(&c.height));
        }
        let b = scatter(&heights, &kind, n, 4.0, (0.0, 0.0), 7, 500);
        assert!(b.len() < 600);
        let total: usize = tiles(&b, 7).values().map(|v| v.len() / 16).sum();
        assert_eq!(total, b.len());
    }
}
