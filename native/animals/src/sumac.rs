//! 붉나무 자리(t85). 숲 가장자리(능선 밖 5 m 안)와 길섶에 2~4그루씩 드문드문.
//! 자리는 눈금 번호의 해시로만 정해져, 어느 네모를 먼저 물어도 같다.

use crate::summit::Ground;

/// 한 그루: [x, z, 돌림, 크기, 모양]
pub const STRIDE: usize = 5;
const CELL: f32 = 14.0;
const FROM_PATH: f32 = 1.8; // 길 가운데에서 줄기까지

fn hash(i: i32, j: i32, k: u32) -> f32 {
    let mut h = (i as u32).wrapping_mul(0x9E37_79B1) ^ (j as u32).wrapping_mul(0x85EB_CA77) ^ k.wrapping_mul(0xC2B2_AE3D);
    h ^= h >> 15;
    h = h.wrapping_mul(0x2C1B_3C6D);
    h ^= h >> 13;
    h = h.wrapping_mul(0x297A_2D39);
    h ^= h >> 16;
    (h >> 8) as f32 / 16_777_216.0
}

/// 가장 가까운 길까지의 거리와 길 위의 점
fn path(ground: &Ground, x: f32, z: f32) -> (f32, f32, f32) {
    let mut best = (f32::MAX, x, z);
    for s in ground.paths {
        let (dx, dz) = (s[2] - s[0], s[3] - s[1]);
        let len = dx * dx + dz * dz;
        let t = if len > 0.0 { (((x - s[0]) * dx + (z - s[1]) * dz) / len).clamp(0.0, 1.0) } else { 0.0 };
        let (px, pz) = (s[0] + dx * t, s[1] + dz * t);
        let d = (px - x).hypot(pz - z);
        if d < best.0 {
            best = (d, px, pz);
        }
    }
    best
}

fn edge(ground: &Ground, x: f32, z: f32) -> bool {
    !ground.ridge(x, z) && [(5.0, 0.0), (-5.0, 0.0), (0.0, 5.0), (0.0, -5.0)].iter().any(|(a, b)| ground.ridge(x + a, z + b))
}

fn free(ground: &Ground, x: f32, z: f32) -> bool {
    path(ground, x, z).0 >= FROM_PATH && !ground.clears.iter().any(|c| (c[0] - x).powi(2) + (c[1] - z).powi(2) < c[2] * c[2])
}

/// 눈금 (i, j) 의 무리
fn clump(ground: &Ground, i: i32, j: i32, out: &mut Vec<[f32; STRIDE]>) {
    let (ox, oz) = (i as f32 * CELL, j as f32 * CELL);
    // 가장자리: 칸 안을 몇 번 찔러 처음 걸리는 곳
    let mut at = None;
    if hash(i, j, 1) < 0.45 {
        at = (0..6).map(|n| (ox + hash(i, j, 10 + n) * CELL, oz + hash(i, j, 20 + n) * CELL)).find(|&(x, z)| edge(ground, x, z));
    }
    // 길섶: 칸 가운데에서 가까운 길 옆 2~3.5 m. 길 점이 이 칸에 있을 때만(이웃 칸과 겹치지 않게)
    if at.is_none() && hash(i, j, 2) < 0.30 {
        let (d, px, pz) = path(ground, ox + CELL * 0.5, oz + CELL * 0.5);
        if d < CELL && (px / CELL).floor() as i32 == i && (pz / CELL).floor() as i32 == j {
            let a = hash(i, j, 3) * std::f32::consts::TAU;
            let side = 2.4 + hash(i, j, 4) * 1.2;
            at = Some((px + a.cos() * side, pz + a.sin() * side));
        }
    }
    let Some((x, z)) = at else { return };
    let count = 2 + (hash(i, j, 5) * 3.0) as u32;
    for n in 0..count {
        let a = hash(i, j, 30 + n) * std::f32::consts::TAU;
        let r = if n == 0 { 0.0 } else { 1.1 + hash(i, j, 40 + n) * 1.4 };
        let (px, pz) = (x + a.cos() * r, z + a.sin() * r);
        if free(ground, px, pz) {
            let size = (if n == 0 { 0.8 } else { 0.5 }) + hash(i, j, 50 + n) * 0.3;
            out.push([px, pz, hash(i, j, 60 + n) * std::f32::consts::TAU, size, (hash(i, j, 70 + n) * 3.0).floor()]);
        }
    }
}

const FRESH: u8 = 6; // 민물(biomes.gd)

/// 개울·못의 바로 바깥 7 m 안: 물이 아니고 둘레에 민물이 있다
fn bank(ground: &Ground, x: f32, z: f32) -> bool {
    ground.biome(x, z).is_some_and(|b| b != FRESH) && [(7.0, 0.0), (-7.0, 0.0), (0.0, 7.0), (0.0, -7.0)].iter().any(|(a, b)| ground.biome(x + a, z + b) == Some(FRESH))
}

/// 개울가와 젖은 골짜기 밑의 오리나무: 2~4그루씩. 줄의 뜻은 붉나무와 같고 크기는 0.6~0.9
pub fn alders(ground: &Ground, x0: f32, z0: f32, w: f32, d: f32) -> Vec<f32> {
    let mut found: Vec<[f32; STRIDE]> = Vec::new();
    for j in ((z0 - 8.0) / CELL).floor() as i32..=((z0 + d + 8.0) / CELL).floor() as i32 {
        for i in ((x0 - 8.0) / CELL).floor() as i32..=((x0 + w + 8.0) / CELL).floor() as i32 {
            if hash(i, j, 100) >= 0.55 {
                continue;
            }
            let (ox, oz) = (i as f32 * CELL, j as f32 * CELL);
            let Some((x, z)) = (0..6).map(|n| (ox + hash(i, j, 110 + n) * CELL, oz + hash(i, j, 120 + n) * CELL)).find(|&(x, z)| bank(ground, x, z)) else { continue };
            for n in 0..2 + (hash(i, j, 105) * 3.0) as u32 {
                let a = hash(i, j, 130 + n) * std::f32::consts::TAU;
                let r = if n == 0 { 0.0 } else { 1.6 + hash(i, j, 140 + n) * 1.8 };
                let (px, pz) = (x + a.cos() * r, z + a.sin() * r);
                if bank(ground, px, pz) && free(ground, px, pz) {
                    let size = 0.6 + hash(i, j, 150 + n) * 0.3;
                    found.push([px, pz, hash(i, j, 160 + n) * std::f32::consts::TAU, size, (hash(i, j, 170 + n) * 3.0).floor()]);
                }
            }
        }
    }
    found.iter().filter(|s| s[0] >= x0 && s[0] < x0 + w && s[1] >= z0 && s[1] < z0 + d).flatten().copied().collect()
}

/// 네모 [x0, x0+w) x [z0, z0+d) 안의 붉나무
pub fn spots(ground: &Ground, x0: f32, z0: f32, w: f32, d: f32) -> Vec<f32> {
    let mut found = Vec::new();
    for j in ((z0 - 8.0) / CELL).floor() as i32..=((z0 + d + 8.0) / CELL).floor() as i32 {
        for i in ((x0 - 8.0) / CELL).floor() as i32..=((x0 + w + 8.0) / CELL).floor() as i32 {
            clump(ground, i, j, &mut found);
        }
    }
    found.iter().filter(|s| s[0] >= x0 && s[0] < x0 + w && s[1] >= z0 && s[1] < z0 + d).flatten().copied().collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn alders_stand_on_banks_only() {
        // z 0~16 m 가 동서로 흐르는 개울
        let heights = vec![5.0; 128 * 128];
        let biomes: Vec<u8> = (0..128 * 128).map(|k| if k / 128 == 64 { FRESH } else { 3 }).collect();
        let g = Ground { heights: &heights, size: 128, cell: 16.0, biomes: &biomes, biome_size: 128, biome_cell: 16.0, paths: &[], clears: &[], species: true, rowan: true, styrax: true };
        let all = alders(&g, -200.0, -60.0, 400.0, 140.0);
        let list = all.as_chunks::<STRIDE>().0;
        assert!(list.len() > 20, "{}", list.len());
        assert!(list.iter().all(|s| (s[1] >= -7.0 && s[1] < 0.0) || (s[1] >= 16.0 && s[1] < 23.0)), "물속이나 물에서 먼 곳");
    }

    #[test]
    fn edge_and_roadside_only_sparse_and_stable() {
        // 북쪽 절반(z < 0)이 능선 숲, 남쪽에 동서 길 하나
        let heights = vec![20.0; 128 * 128];
        let biomes: Vec<u8> = (0..128 * 128).map(|k| if k / 128 < 64 { 5 } else { 1 }).collect();
        let paths = [[-200.0, 100.0, 200.0, 100.0]];
        let g = Ground { heights: &heights, size: 128, cell: 16.0, biomes: &biomes, biome_size: 128, biome_cell: 16.0, paths: &paths, clears: &[], species: true, rowan: true, styrax: true };
        let all = spots(&g, -200.0, -40.0, 400.0, 180.0);
        let list = all.as_chunks::<STRIDE>().0;
        let (by_edge, by_path): (Vec<&[f32; STRIDE]>, Vec<&[f32; STRIDE]>) = list.iter().partition(|s| s[1] < 50.0);
        assert!(by_edge.len() > 10 && by_path.len() > 5, "가장자리 {} 길섶 {}", by_edge.len(), by_path.len());
        assert!(by_edge.iter().all(|s| s[1] > -3.0 && s[1] < 8.0), "숲 속이나 들판에 섬");
        assert!(by_path.iter().all(|s| (s[1] - 100.0).abs() >= FROM_PATH && (s[1] - 100.0).abs() < 7.0), "길에서 벗어남");
        // 드문드문: 400 m 가장자리에 150 그루 아래
        assert!(by_edge.len() < 150);
        let parts = spots(&g, -200.0, -40.0, 200.0, 180.0).len() + spots(&g, 0.0, -40.0, 200.0, 180.0).len();
        assert_eq!(parts, all.len());
    }
}
