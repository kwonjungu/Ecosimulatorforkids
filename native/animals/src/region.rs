//! 다른 동네(우포) 식물 놓기(U5). 덮개(4 m 마다 0~10)와 물 깊이로 한 청크(64 m)의 자리를 정한다.
//! 같은 씨앗이면 늘 같은 결과. 노드는 만지지 않는다. 규칙 표는 world/region_rules.gd.

use godot::prelude::*;

const V: usize = 513; // 덮개와 높이 꼭짓점 (4 m)
const N: usize = 128; // 물낯 칸 (16 m)
const CHUNK: f32 = 64.0;
/// 규칙 한 줄의 칸 수
pub const ROW: usize = 17;
/// 나온 것 하나: 모양 번호, 축 셋(9), 자리(3), 빛깔(4)
pub const OUT: usize = 17;
const PATH: u8 = 9;
const ANY: u8 = 255;
const MARGIN: usize = 26; // 거리를 재는 둘레 (4 m 칸, 104 m)
const SIDE: usize = 17 + MARGIN * 2;
const FAR_WATER: f32 = 100.0;
const CAP: usize = 2600; // 한 청크에 놓는 것의 윗수
/// 놓는 법 3: 세계 격자에 줄 맞춰(논의 벼). 간격은 dmin(x), dmax(z)
const GRID: u8 = 3;
/// 같은 격자에서 덮개 경계에 걸친 칸만(몇 점만 그 덮개). 격자 줄이 비워 둔 맨흙을 풀로 메운다
const EDGE: u8 = 4;
const STEP_M: f32 = 0.25; // 한 조각의 귀퉁이 높이 차이가 이보다 크면 논의 턱이다
const BANK_M: f32 = 1.2; // 경계 풀(EDGE)은 둑 비탈도 이 높이차까지 덮는다

pub struct Land<'a> {
    pub cover: &'a [u8],
    pub heights: &'a [f32],
    /// 칸의 물낯. 물칸이 아니면 NaN
    pub surface: &'a [f32],
}

pub(crate) fn hash(a: i64, b: i64, c: i64) -> u64 {
    let mut h = (a as u64).wrapping_mul(0x9E37_79B9_7F4A_7C15) ^ (b as u64).wrapping_mul(0xC2B2_AE3D_27D4_EB4F) ^ (c as u64).wrapping_mul(0x1656_67B1_9E37_79F9);
    h ^= h >> 30;
    h = h.wrapping_mul(0xBF58_476D_1CE4_E5B9);
    h ^= h >> 27;
    h = h.wrapping_mul(0x94D0_49BB_1331_11EB);
    h ^ (h >> 31)
}

pub(crate) struct Rng(pub(crate) u64);

impl Rng {
    pub(crate) fn next(&mut self) -> f32 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        (self.0 >> 40) as f32 / (1u32 << 24) as f32
    }
}

/// 값 잡음 0..1
pub(crate) fn noise(x: f32, z: f32, cell: f32, salt: i64) -> f32 {
    let (u, v) = (x / cell, z / cell);
    let (i, j) = (u.floor(), v.floor());
    let (a, b) = (u - i, v - j);
    let (a, b) = (a * a * (3.0 - 2.0 * a), b * b * (3.0 - 2.0 * b));
    let h = |p: f32, q: f32| (hash(p as i64, q as i64, salt) >> 40) as f32 / (1u32 << 24) as f32;
    (h(i, j) * (1.0 - a) + h(i + 1.0, j) * a) * (1.0 - b) + (h(i, j + 1.0) * (1.0 - a) + h(i + 1.0, j + 1.0) * a) * b
}

/// 값 잡음에서 위쪽 share 만큼의 넓이에 드는 문턱 (값 잡음의 퍼짐을 보고 잰 근사)
fn threshold(share: f32) -> f32 {
    const Q: [(f32, f32); 8] = [(0.0, 1.0), (0.05, 0.82), (0.10, 0.76), (0.25, 0.64), (0.50, 0.50), (0.75, 0.36), (0.90, 0.24), (1.0, 0.0)];
    for w in Q.windows(2) {
        if share <= w[1].0 {
            return w[0].1 + (w[1].1 - w[0].1) * (share - w[0].0) / (w[1].0 - w[0].0);
        }
    }
    0.0
}

impl Land<'_> {
    fn vertex(&self, x: i64, z: i64) -> usize {
        z.clamp(0, V as i64 - 1) as usize * V + x.clamp(0, V as i64 - 1) as usize
    }

    pub fn cover_at(&self, x: f32, z: f32) -> u8 {
        self.cover[self.vertex(((x + 1024.0) / 4.0).round() as i64, ((z + 1024.0) / 4.0).round() as i64)]
    }

    pub fn height(&self, x: f32, z: f32) -> f32 {
        let gx = ((x + 1024.0) / 4.0).clamp(0.0, V as f32 - 1.001);
        let gz = ((z + 1024.0) / 4.0).clamp(0.0, V as f32 - 1.001);
        let (i, j) = (gx as i64, gz as i64);
        let (a, b) = (gx - i as f32, gz - j as f32);
        let h = |i: i64, j: i64| self.heights[self.vertex(i, j)];
        (h(i, j) * (1.0 - a) + h(i + 1, j) * a) * (1.0 - b) + (h(i, j + 1) * (1.0 - a) + h(i + 1, j + 1) * a) * b
    }

    /// 이 자리를 덮을 수 있는 물낯: 제 칸, 아니면 이웃 물칸 가운데 높은 것. 없으면 NaN
    pub fn level(&self, x: f32, z: f32) -> f32 {
        let at = |v: f32| ((v + 1024.0) / 16.0).floor() as i64;
        let cell = |i: i64, j: i64| self.surface[j.clamp(0, N as i64 - 1) as usize * N + i.clamp(0, N as i64 - 1) as usize];
        let (i, j) = (at(x), at(z));
        let own = cell(i, j);
        if own.is_finite() {
            return own;
        }
        let mut best = f32::NAN;
        for dj in -1..=1 {
            for di in -1..=1 {
                best = best.max(cell(i + di, j + dj)); // f32::max 는 NaN 을 건너뛴다
            }
        }
        best
    }

    pub fn depth(&self, x: f32, z: f32) -> f32 {
        let level = self.level(x, z);
        if level.is_finite() { (level - self.height(x, z)).max(0.0) } else { 0.0 }
    }
}

/// 둘레 격자에서 참인 점까지의 거리(m). 두 번 훑는 근사
fn distance(mark: &[bool]) -> Vec<f32> {
    let mut d: Vec<f32> = mark.iter().map(|&m| if m { 0.0 } else { 1.0e9 }).collect();
    let side = SIDE as i64;
    let mut sweep = |back: bool| {
        for n in 0..SIDE * SIDE {
            let k = if back { SIDE * SIDE - 1 - n } else { n };
            let (x, z) = ((k % SIDE) as i64, (k / SIDE) as i64);
            let s: i64 = if back { 1 } else { -1 };
            for (dx, dz, w) in [(s, 0, 4.0), (0, s, 4.0), (s, s, 5.66), (-s, s, 5.66)] {
                let (px, pz) = (x + dx, z + dz);
                if px >= 0 && pz >= 0 && px < side && pz < side {
                    let v = d[(pz * side + px) as usize] + w;
                    if v < d[k] {
                        d[k] = v;
                    }
                }
            }
        }
    };
    sweep(false);
    sweep(true);
    d
}

/// 종류별 [모양 번호, 축 x, 축 y, 축 z, 자리, 빛깔] 목록
pub fn place(land: &Land, chunk: (i32, i32), seed: i64, rows: &[f32], heights_of: &[Vec<f32>], keep: &[[f32; 4]]) -> Vec<Vec<f32>> {
    let mut out: Vec<Vec<f32>> = vec![Vec::new(); heights_of.len()];
    if land.cover.len() != V * V || land.heights.len() != V * V || land.surface.len() != N * N || !(0..32).contains(&chunk.0) || !(0..32).contains(&chunk.1) {
        return out;
    }
    let (ox, oz) = (-1024.0 + chunk.0 as f32 * CHUNK, -1024.0 + chunk.1 as f32 * CHUNK);
    let point = |k: usize| (ox + ((k % SIDE) as f32 - MARGIN as f32) * 4.0, oz + ((k / SIDE) as f32 - MARGIN as f32) * 4.0);
    let wet: Vec<bool> = (0..SIDE * SIDE).map(|k| { let (x, z) = point(k); land.depth(x, z) > 0.02 }).collect();
    let to_water = distance(&wet);
    let to_land = distance(&wet.iter().map(|w| !w).collect::<Vec<_>>());
    let to_path = distance(&(0..SIDE * SIDE).map(|k| { let (x, z) = point(k); land.cover_at(x, z) == PATH }).collect::<Vec<_>>());
    let near = |d: &[f32], x: f32, z: f32| {
        let i = (((x - ox) / 4.0).round() as i64 + MARGIN as i64).clamp(0, SIDE as i64 - 1) as usize;
        let j = (((z - oz) / 4.0).round() as i64 + MARGIN as i64).clamp(0, SIDE as i64 - 1) as usize;
        d[j * SIDE + i]
    };
    let mut taken: Vec<(f32, f32)> = Vec::new(); // 서로 띄우는 것(나무)은 줄끼리 함께 센다
    let mut edge: Vec<Vec<f32>> = vec![Vec::new(); heights_of.len()]; // 경계 풀은 솎은 뒤에 더한다
    let mut lined = vec![false; heights_of.len()]; // 격자로 놓은 종류는 윗수로 솎지 않는다(줄이 빠진다)
    for (n, r) in rows.as_chunks::<ROW>().0.iter().enumerate() {
        let [cover, kind, per100, mode, dmin, dmax, smin, smax, patch, share, near_m, spacing, path_m, range_m, sink, tilt, clear_path] = *r;
        let (cover, kind, mode) = (cover as u8, kind as usize, mode as u8);
        if kind >= heights_of.len() || heights_of[kind].is_empty() || per100 <= 0.0 {
            continue;
        }
        let mut rng = Rng(hash(seed, i64::from(chunk.0) * 4099 + i64::from(chunk.1), n as i64 + 1) | 1);
        if mode == GRID || mode == EDGE {
            if dmin <= 0.0 || dmax <= 0.0 {
                continue;
            }
            if mode == GRID {
                lined[kind] = true;
            }
            let (hx, hz) = (dmin * 0.5, dmax * 0.5);
            // 중심이 이 덩이에 든 칸. 이웃 덩이와 같은 식으로 세므로 줄이 이어진다
            let centers = |from: f32, step: f32| {
                let first = (from / step - 0.5).floor() as i64;
                (first..).map(move |i| (i as f32 + 0.5) * step).skip_while(move |&v| v < from).take_while(move |&v| v < from + CHUNK)
            };
            for z in centers(oz, dmax) {
                for x in centers(ox, dmin) {
                    let spots = [(x, z), (x - hx, z - hz), (x + hx, z - hz), (x - hx, z + hz), (x + hx, z + hz)];
                    let inside = spots.iter().filter(|&&(px, pz)| cover == ANY || land.cover_at(px, pz) == cover).count();
                    if inside == 0 || !spots.iter().all(|&(px, pz)| land.cover_at(px, pz) != PATH && land.depth(px, pz) <= 0.0) {
                        continue;
                    }
                    let corners = spots[1..].iter().map(|&(px, pz)| land.height(px, pz));
                    let (low, high) = corners.fold((f32::MAX, f32::MIN), |(a, b), h| (a.min(h), b.max(h)));
                    // 벼는 덮개 안의 평평한 칸에만, 경계 풀은 걸친 칸과 벼가 못 서는 비탈 칸에
                    let flat = high - low <= STEP_M;
                    let fits = if mode == GRID { inside == spots.len() && flat } else { (inside < spots.len() || !flat) && high - low <= BANK_M };
                    if !fits || (path_m > 0.0 && near(&to_path, x, z) > path_m.max(4.0)) || (clear_path > 0.0 && near(&to_path, x, z) < clear_path) {
                        continue;
                    }
                    if keep.iter().any(|k| x >= k[0] && z >= k[1] && x < k[0] + k[2] && z < k[1] + k[3]) {
                        continue;
                    }
                    let variant = (rng.next() * heights_of[kind].len() as f32) as usize % heights_of[kind].len();
                    let tall = heights_of[kind][variant];
                    let s = smin + (smax - smin) * rng.next();
                    let turn = if rng.next() < 0.5 { 1.0 } else { -1.0 };
                    let (gx, gz) = ((land.height(x + 2.0, z) - land.height(x - 2.0, z)) / 4.0, (land.height(x, z + 2.0) - land.height(x, z - 2.0)) / 4.0);
                    let up = Vector3::new(-gx * tilt, 1.0, -gz * tilt).normalized();
                    let side = Vector3::new(turn, 0.0, 0.0);
                    let ax = (side - up * side.dot(up)).normalized();
                    let az = ax.cross(up);
                    let y = land.height(x, z) - tall * s * sink;
                    let list = if mode == EDGE { &mut edge[kind] } else { &mut out[kind] };
                    list.push(variant as f32);
                    for v in [ax * s, up * s, az * s] {
                        list.extend([v.x, v.y, v.z]);
                    }
                    list.extend([x, y, z, rng.next(), rng.next(), rng.next(), range_m / 100.0]);
                }
            }
            continue;
        }
        let mean = per100 * CHUNK * CHUNK / 100.0;
        let count = mean as usize + usize::from(rng.next() < mean.fract());
        for _ in 0..count {
            let (x, z) = (ox + rng.next() * CHUNK, oz + rng.next() * CHUNK);
            // 덮개 경계의 4 m 계단이 보이지 않게 2~3 m 흔들어 읽는다
            let here = land.cover_at(x + (noise(x, z, 7.0, 11) - 0.5) * 5.0, z + (noise(x, z, 7.0, 12) - 0.5) * 5.0);
            if here == PATH || (cover != ANY && here != cover) {
                continue;
            }
            if patch > 0.0 && noise(x, z, patch, 100 + kind as i64) < threshold(share) {
                continue;
            }
            let depth = land.depth(x, z);
            let ok = match mode {
                0 => depth <= 0.0 && (near_m <= 0.0 || near(&to_water, x, z) <= near_m),
                1 => depth >= dmin && depth <= dmax,
                _ => depth > 0.02 && near(&to_land, x, z) <= if near_m > 0.0 { near_m } else { FAR_WATER },
            };
            if !ok || (path_m > 0.0 && near(&to_path, x, z) > path_m.max(4.0)) || (clear_path > 0.0 && near(&to_path, x, z) < clear_path) {
                continue;
            }
            if keep.iter().any(|k| x >= k[0] && z >= k[1] && x < k[0] + k[2] && z < k[1] + k[3]) {
                continue;
            }
            if spacing > 0.0 {
                if taken.iter().any(|&(a, b)| (a - x) * (a - x) + (b - z) * (b - z) < spacing * spacing) {
                    continue;
                }
                taken.push((x, z));
            }
            let variant = (rng.next() * heights_of[kind].len() as f32) as usize % heights_of[kind].len();
            let tall = heights_of[kind][variant];
            let s = smin + (smax - smin) * rng.next();
            let yaw = rng.next() * std::f32::consts::TAU;
            // 비탈 쪽으로 tilt 만큼 기운다
            let (gx, gz) = ((land.height(x + 2.0, z) - land.height(x - 2.0, z)) / 4.0, (land.height(x, z + 2.0) - land.height(x, z - 2.0)) / 4.0);
            let up = if mode == 2 { Vector3::UP } else { Vector3::new(-gx * tilt, 1.0, -gz * tilt).normalized() };
            let side = Vector3::new(yaw.cos(), 0.0, -yaw.sin());
            let ax = (side - up * side.dot(up)).normalized();
            let az = ax.cross(up);
            let y = if mode == 2 { land.level(x, z) } else { land.height(x, z) } - tall * s * sink;
            let list = &mut out[kind];
            list.push(variant as f32);
            for v in [ax * s, up * s, az * s] {
                list.extend([v.x, v.y, v.z]);
            }
            list.extend([x, y, z, rng.next(), rng.next(), rng.next(), range_m / 100.0]);
        }
    }
    let total: usize = out.iter().zip(&lined).filter(|(_, &grid)| !grid).map(|(l, _)| l.len() / OUT).sum();
    if total > CAP {
        let share = CAP as f32 / total as f32;
        for (list, _) in out.iter_mut().zip(&lined).filter(|(_, &grid)| !grid) {
            let mut carry = 0.0;
            *list = list.as_chunks::<OUT>().0.iter().filter(|_| { carry += share; let take = carry >= 1.0; if take { carry -= 1.0; } take }).flatten().copied().collect();
        }
    }
    for (list, more) in out.iter_mut().zip(edge) {
        list.extend(more);
    }
    out
}

/// 솎아 낼 만큼 큰 것: 이보다 낮은 풀은 눈높이 아래라 남긴다
const TALL_M: f32 = 0.9;
/// 창 하나: [눈 x, 눈 z, 보는 쪽 x, z(길이 1), 눈에서의 반 폭, 1 m 마다 넓어지는 폭, 길이]
pub const VIEW: usize = 7;

/// 다 놓은 목록(OUT 칸씩)에서 트인 창에 걸린 큰 것만 뺀다. 난수를 쓰지 않으므로 남은 것의 자리는 그대로다
pub fn open_view(items: &[f32], tall: &[f32], wide: &[f32], views: &[f32]) -> Vec<f32> {
    let blocks = |item: &[f32; OUT]| {
        let variant = item[0] as usize;
        let s = (item[1] * item[1] + item[2] * item[2] + item[3] * item[3]).sqrt();
        if tall.get(variant).copied().unwrap_or(0.0) * s < TALL_M {
            return false;
        }
        // 갓이 창 안으로 드리우는 것도 뺀다(가장자리 잎은 성겨서 반지름의 7할만)
        let r = wide.get(variant).copied().unwrap_or(0.0) * s * 0.7;
        views.as_chunks::<VIEW>().0.iter().any(|&[ex, ez, dx, dz, half, spread, long]| {
            let (px, pz) = (item[10] - ex, item[12] - ez);
            let along = px * dx + pz * dz;
            along > 0.0 && along - r < long && (pz * dx - px * dz).abs() - r < half + along * spread
        })
    };
    items.as_chunks::<OUT>().0.iter().filter(|i| !blocks(i)).flatten().copied().collect()
}

/// 억새 얼룩의 후보 [x, z, 반지름]. 96 m 눈금에 흔들어 찍고 섞는다. 앞에서부터 땅이 맞는 것을 골라 쓴다
pub fn silver_patches(seed: i64) -> Vec<f32> {
    let mut all: Vec<(u64, [f32; 3])> = Vec::new();
    for j in 0..21 {
        for i in 0..21 {
            let mut rng = Rng(hash(seed, 7001 + i, j) | 1);
            rng.next();
            let x = -1008.0 + (i as f32 + rng.next()) * 96.0;
            let z = -1008.0 + (j as f32 + rng.next()) * 96.0;
            all.push((hash(seed, j * 977 + i, 7002), [x, z, 2.0 + 5.0 * rng.next()]));
        }
    }
    all.sort_by_key(|a| a.0);
    all.into_iter().flat_map(|a| a.1).collect()
}

/// 한 청크의 억새 포기 [x, z, 크기, 모양(0~3), 돌림]. patches 는 고른 얼룩 [x, z, 반지름]
pub fn silver_tufts(chunk: (i32, i32), seed: i64, patches: &[f32]) -> Vec<f32> {
    const STEP: f32 = 1.5;
    let (ox, oz) = (-1024.0 + chunk.0 as f32 * CHUNK, -1024.0 + chunk.1 as f32 * CHUNK);
    let mut out = Vec::new();
    for &[cx, cz, r] in patches.as_chunks::<3>().0 {
        if cx + r * 1.3 < ox || cx - r * 1.3 >= ox + CHUNK || cz + r * 1.3 < oz || cz - r * 1.3 >= oz + CHUNK {
            continue;
        }
        let n = (r * 1.3 / STEP).ceil() as i64;
        for gz in -n..=n {
            for gx in -n..=n {
                let mut rng = Rng(hash(seed ^ i64::from(cx.to_bits()), gx * 4099 + gz, i64::from(cz.to_bits())) | 1);
                rng.next();
                let x = cx + gx as f32 * STEP + (rng.next() - 0.5) * 0.9;
                let z = cz + gz as f32 * STEP + (rng.next() - 0.5) * 0.9;
                if x < ox || x >= ox + CHUNK || z < oz || z >= oz + CHUNK {
                    continue;
                }
                // 가장자리는 울퉁불퉁하고, 밖으로 갈수록 성기고 작다
                let d = ((x - cx).powi(2) + (z - cz).powi(2)).sqrt() / (r * (0.7 + 0.6 * noise(x, z, 4.0, 7003)));
                if d > 1.0 || rng.next() < 0.75 * d * d {
                    continue;
                }
                let pick = rng.next();
                let variant = if d > 0.75 { 3.0 } else if d > 0.5 || pick > 0.8 { 2.0 } else if pick > 0.4 { 1.0 } else { 0.0 };
                let scale = (1.08 - 0.3 * d) * (0.9 + 0.2 * rng.next());
                out.extend([x, z, scale, variant, rng.next() * std::f32::consts::TAU]);
            }
        }
    }
    out
}

#[derive(GodotClass)]
#[class(base=RefCounted, init)]
pub struct BionRegion {}

#[godot_api]
impl BionRegion {
    /// 트인 창(VIEW 칸씩)에 걸린 큰 것을 뺀 목록. tall, wide 는 모양별 키와 반지름
    #[func]
    fn open_view(&self, items: PackedFloat32Array, tall: PackedFloat32Array, wide: PackedFloat32Array, views: PackedFloat32Array) -> PackedFloat32Array {
        PackedFloat32Array::from(open_view(items.as_slice(), tall.as_slice(), wide.as_slice(), views.as_slice()).as_slice())
    }

    #[func]
    fn silver_patches(&self, seed: i64) -> PackedFloat32Array {
        PackedFloat32Array::from(silver_patches(seed).as_slice())
    }

    #[func]
    fn silver_tufts(&self, chunk: Vector2i, seed: i64, patches: PackedFloat32Array) -> PackedFloat32Array {
        PackedFloat32Array::from(silver_tufts((chunk.x, chunk.y), seed, patches.as_slice()).as_slice())
    }

    /// t118: 튼 창의 물가 풀(shore.rs). kinds 는 [줄, 여뀌, 키 큰 풀, 씨 이삭] 의 모양별 키
    #[func]
    #[allow(clippy::too_many_arguments)]
    fn shore(&self, chunk: Vector2i, seed: i64, cover: PackedByteArray, heights: PackedFloat32Array, surface: PackedFloat32Array, views: PackedFloat32Array, kinds: VarArray) -> VarDictionary {
        if !crate::shore::fits(cover.len(), heights.len(), surface.len()) {
            return VarDictionary::new();
        }
        let land = Land { cover: cover.as_slice(), heights: heights.as_slice(), surface: surface.as_slice() };
        crate::shore::dictionary(crate::shore::shore(&land, (chunk.x, chunk.y), seed, views.as_slice(), &crate::shore::heights(&kinds)))
    }

    /// t118: 마름 무리와 물가 안쪽의 자라풀, 생이가래(shore.rs). kinds 는 [마름, 자라풀, 생이가래] 의 모양별 키
    #[func]
    fn mats(&self, chunk: Vector2i, seed: i64, cover: PackedByteArray, heights: PackedFloat32Array, surface: PackedFloat32Array, kinds: VarArray) -> VarDictionary {
        if !crate::shore::fits(cover.len(), heights.len(), surface.len()) {
            return VarDictionary::new();
        }
        let land = Land { cover: cover.as_slice(), heights: heights.as_slice(), surface: surface.as_slice() };
        crate::shore::dictionary(crate::shore::mats(&land, (chunk.x, chunk.y), seed, &crate::shore::heights(&kinds)))
    }

    /// kinds[i] 는 그 종류의 모양별 키. keep 은 네모 [x, z, 너비, 깊이] 를 이어 붙인 것. 결과: 종류 번호 -> 숫자 배열
    #[func]
    #[allow(clippy::too_many_arguments)]
    fn place(&self, chunk: Vector2i, seed: i64, cover: PackedByteArray, heights: PackedFloat32Array, surface: PackedFloat32Array, rows: PackedFloat32Array, kinds: VarArray, keep: PackedFloat32Array) -> VarDictionary {
        let heights_of: Vec<Vec<f32>> = kinds.iter_shared().map(|v| v.try_to::<PackedFloat32Array>().map(|a| a.to_vec()).unwrap_or_default()).collect();
        let land = Land { cover: cover.as_slice(), heights: heights.as_slice(), surface: surface.as_slice() };
        let keep: Vec<[f32; 4]> = keep.as_slice().as_chunks::<4>().0.to_vec();
        let mut out = VarDictionary::new();
        for (k, list) in place(&land, (chunk.x, chunk.y), seed, rows.as_slice(), &heights_of, &keep).iter().enumerate() {
            if !list.is_empty() {
                out.set(k as i64, &PackedFloat32Array::from(list.as_slice()));
            }
        }
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// 서쪽 반은 깊이 0.5 m 의 마름밭, 동쪽 반은 마른 제방
    fn half() -> (Vec<u8>, Vec<f32>, Vec<f32>) {
        let cover: Vec<u8> = (0..V * V).map(|k| if k % V < 256 { 1 } else { 7 }).collect();
        let heights: Vec<f32> = (0..V * V).map(|k| if k % V < 256 { 9.5 } else { 11.0 }).collect();
        let surface: Vec<f32> = (0..N * N).map(|k| if k % N < 64 { 10.0 } else { f32::NAN }).collect();
        (cover, heights, surface)
    }

    fn row(cover: u8, kind: usize, mode: u8) -> Vec<f32> {
        vec![f32::from(cover), kind as f32, 20.0, f32::from(mode), 0.05, 0.6, 0.8, 1.2, 0.0, 1.0, 0.0, 0.0, 0.0, 60.0, 0.0, 0.0, 0.0]
    }

    fn run(seed: i64) -> Vec<Vec<f32>> {
        let (cover, heights, surface) = half();
        let land = Land { cover: &cover, heights: &heights, surface: &surface };
        let rows = [row(1, 0, 2), row(ANY, 1, 1), row(ANY, 2, 0)].concat();
        place(&land, (15, 16), seed, &rows, &[vec![0.1], vec![2.0], vec![0.3]], &[])
    }

    #[test]
    fn open_view_drops_only_tall_things_inside() {
        let item = |x: f32, z: f32, variant: f32| {
            let mut v = [0.0f32; OUT];
            (v[0], v[1], v[10], v[12]) = (variant, 1.0, x, z);
            v
        };
        // 남쪽(+z)을 보는 창: 눈 반 폭 4, 60 m. 모양 0 은 큰 나무(갓 5 m), 1 은 낮은 풀
        let items = [item(0.0, 30.0, 0.0), item(0.0, 30.0, 1.0), item(0.0, -30.0, 0.0), item(30.0, 30.0, 0.0), item(7.0, 5.0, 0.0), item(0.0, 70.0, 0.0)].concat();
        let left = open_view(&items, &[8.0, 0.4], &[5.0, 0.3], &[0.0, 0.0, 0.0, 1.0, 4.0, 0.2, 60.0]);
        let at: Vec<(f32, f32, f32)> = left.as_chunks::<OUT>().0.iter().map(|i| (i[10], i[12], i[0])).collect();
        assert_eq!(at, vec![(0.0, 30.0, 1.0), (0.0, -30.0, 0.0), (30.0, 30.0, 0.0), (0.0, 70.0, 0.0)]);
    }

    #[test]
    fn silver_grass_grows_in_patches() {
        let patches = [10.0, 10.0, 6.0, 63.0, 20.0, 5.0];
        let chunks = [(16, 16), (15, 16), (17, 16)];
        let got: Vec<f32> = chunks.iter().flat_map(|&c| silver_tufts(c, 5, &patches)).collect();
        assert_eq!(silver_tufts((16, 16), 5, &patches), silver_tufts((16, 16), 5, &patches));
        let all = got.as_chunks::<5>().0;
        assert!(all.len() > 30 && all.iter().all(|t| patches.as_chunks::<3>().0.iter().any(|p| ((t[0] - p[0]).powi(2) + (t[1] - p[1]).powi(2)).sqrt() <= p[2] * 1.3)));
        assert!(all.iter().any(|t| t[0] >= 64.0), "청크를 넘는 얼룩이 잘림");
        assert_eq!(silver_patches(3).len(), 441 * 3);
    }

    #[test]
    fn same_seed_same_places() {
        assert_eq!(run(7), run(7));
        assert_ne!(run(7), run(8));
    }

    #[test]
    fn float_on_water_stand_on_bed_land_stays_dry() {
        let got = run(7);
        assert!(got.iter().all(|l| !l.is_empty()));
        for (kind, list) in got.iter().enumerate() {
            for item in list.as_chunks::<OUT>().0 {
                let (x, y, z) = (item[10], item[11], item[12]);
                assert!((-64.0..=0.0).contains(&x) && (0.0..=64.0).contains(&z), "청크 밖 {x} {z}");
                let (cover, heights, surface) = half();
                let land = Land { cover: &cover, heights: &heights, surface: &surface };
                match kind {
                    0 => assert!((y - 10.0).abs() < 1e-4, "뜬 것 {y}"),
                    1 => assert!((y - land.height(x, z)).abs() < 1e-4, "선 것 {y}"),
                    _ => assert!(land.depth(x, z) <= 0.0, "마른 땅 것이 물속"),
                }
            }
        }
    }

    #[test]
    fn paddy_grid_lines_up_across_chunks() {
        let cover = vec![5u8; V * V];
        let heights = vec![11.0; V * V];
        let surface = vec![f32::NAN; N * N];
        let land = Land { cover: &cover, heights: &heights, surface: &surface };
        let mut paddy = row(5, 0, GRID);
        (paddy[4], paddy[5]) = (2.0, 2.1);
        let mut zs = Vec::new();
        for c in [(16, 16), (16, 17)] {
            let got = place(&land, c, 3, &paddy, &[vec![0.9]], &[]);
            for item in got[0].as_chunks::<OUT>().0 {
                let (x, z) = (item[10], item[12]);
                assert!(((x / 2.0 - 0.5) - (x / 2.0 - 0.5).round()).abs() < 1e-3 && ((z / 2.1 - 0.5) - (z / 2.1 - 0.5).round()).abs() < 1e-3);
                if (x - 1.0).abs() < 0.1 {
                    zs.push(z);
                }
            }
        }
        zs.sort_by(f32::total_cmp);
        assert!(zs.len() > 55 && zs.windows(2).all(|w| (w[1] - w[0] - 2.1).abs() < 1e-3), "{zs:?}");
    }

    #[test]
    fn paddy_edge_is_filled_with_grass() {
        // 서쪽만 논: 벼가 비운 경계 칸을 EDGE 줄이 채운다. 벼 칸과는 겹치지 않고, 논에서 떨어진 칸에는 없다
        let cover: Vec<u8> = (0..V * V).map(|k| if (k % V) < 262 { 5 } else { 0 }).collect();
        let heights = vec![11.0; V * V];
        let surface = vec![f32::NAN; N * N];
        let land = Land { cover: &cover, heights: &heights, surface: &surface };
        let at = |mode: u8| {
            let mut r = row(5, 0, mode);
            (r[4], r[5]) = (2.0, 2.1);
            let got = place(&land, (16, 16), 3, &r, &[vec![0.9]], &[]);
            got[0].as_chunks::<OUT>().0.iter().map(|item| (item[10], item[12])).collect::<Vec<_>>()
        };
        let (rice, grass) = (at(GRID), at(EDGE));
        let east = rice.iter().map(|p| p.0).fold(f32::MIN, f32::max);
        assert!(!grass.is_empty() && grass.iter().all(|p| p.0 > east + 1.0 && p.0 < east + 5.0), "{east} {grass:?}");
        assert!(grass.iter().any(|p| (p.0 - east - 2.0).abs() < 0.01), "벼 바로 옆 칸이 빔");
        // 논 전체가 둑 비탈(1m 에 0.36m)이면 벼는 못 서고 경계 풀이 덮는다
        let slope: Vec<f32> = (0..V * V).map(|k| (k % V) as f32 * -1.44 + 400.0).collect();
        let all: Vec<u8> = vec![5; V * V];
        let land = Land { cover: &all, heights: &slope, surface: &surface };
        let mut r = row(5, 0, EDGE);
        (r[4], r[5]) = (2.0, 2.1);
        assert!(!place(&land, (16, 16), 3, &r, &[vec![0.9]], &[])[0].is_empty(), "비탈이 빔");
    }

    #[test]
    fn chunk_has_a_ceiling_and_outside_is_empty() {
        let (cover, heights, surface) = half();
        let land = Land { cover: &cover, heights: &heights, surface: &surface };
        let mut many = row(ANY, 0, 0);
        many[2] = 500.0;
        let got = place(&land, (16, 16), 1, &many, &[vec![1.0]], &[]);
        assert!(got[0].len() / OUT <= CAP + 1);
        assert!(place(&land, (32, 0), 1, &many, &[vec![1.0]], &[])[0].is_empty());
    }
}
