//! t118: 우포 물가. 튼 창의 맨 흙띠를 무릎 아래 풀로 메우고, 둑에서 3~25 m 물낯에 마름 무리를 띄운다.
//! 규칙 표(world/region_rules.gd)와 따로 자기 난수를 쓴다. 나온 꼴은 region.rs 와 같다.

use crate::region::{hash, noise, Land, Rng, OUT, VIEW};
use godot::prelude::*;

const CHUNK: f32 = 64.0;
const PATH: u8 = 9;
/// 물가 풀의 키(m): 줄 어린 포기, 고마리 자리(꽃 여뀌), 이삭사초·골풀 자리(키 큰 풀), 씨 이삭 풀
type Set = (usize, f32, f32, (f32, f32), f32, (f32, f32), (f32, f32));
const SHORE_M: [(f32, f32); 4] = [(0.40, 0.58), (0.20, 0.34), (0.30, 0.52), (0.28, 0.48)];
#[cfg(test)]
const SHORE_TOP_M: f32 = 0.6;

/// 한 점에서 (dry 면 물, 아니면 마른 땅)이 far m 안에 있는가. 여덟 쪽을 두 거리로 본다
fn touches(land: &Land, x: f32, z: f32, far: f32, water: bool) -> bool {
    (0..16).any(|k| {
        let (a, r) = ((k % 8) as f32 * std::f32::consts::FRAC_PI_4, if k < 8 { far * 0.5 } else { far });
        (land.depth(x + a.cos() * r, z + a.sin() * r) > 0.02) == water
    })
}

fn push(list: &mut Vec<f32>, variant: usize, s: f32, yaw: f32, at: Vector3, tint: [f32; 3], range_m: f32) {
    let (c, n) = (yaw.cos() * s, yaw.sin() * s);
    list.push(variant as f32);
    list.extend([c, 0.0, -n, 0.0, s, 0.0, n, 0.0, c]);
    list.extend([at.x, at.y, at.z, tint[0], tint[1], tint[2], range_m / 100.0]);
}

fn in_view(views: &[f32], x: f32, z: f32) -> bool {
    views.as_chunks::<VIEW>().0.iter().any(|&[ex, ez, dx, dz, half, spread, long]| {
        let (px, pz) = (x - ex, z - ez);
        let along = px * dx + pz * dz;
        along > 0.0 && along < long && (pz * dx - px * dz).abs() < half + along * spread
    })
}

/// 창 안의 물가 0~3 m. heights_of 는 [줄, 여뀌, 키 큰 풀, 씨 이삭] 의 모양별 키
pub fn shore(land: &Land, chunk: (i32, i32), seed: i64, views: &[f32], heights_of: &[Vec<f32>]) -> Vec<Vec<f32>> {
    const STEP: f32 = 0.5;
    let mut out = vec![Vec::new(); heights_of.len()];
    let (ox, oz) = (-1024.0 + chunk.0 as f32 * CHUNK, -1024.0 + chunk.1 as f32 * CHUNK);
    let n = (CHUNK / STEP) as i64;
    for j in 0..n {
        for i in 0..n {
            let mut rng = Rng(hash(seed ^ 0x118, i64::from(chunk.0) * 4099 + i64::from(chunk.1), j * n + i + 1) | 1);
            rng.next();
            let x = ox + (i as f32 + rng.next()) * STEP;
            let z = oz + (j as f32 + rng.next()) * STEP;
            if !in_view(views, x, z) || land.cover_at(x, z) == PATH {
                continue;
            }
            let depth = land.depth(x, z);
            let wet = depth > 0.02;
            // 물속은 발목까지(12 cm), 마른 쪽은 물에서 3 m 안
            if depth > 0.12 || !touches(land, x, z, 3.0, !wet) {
                continue;
            }
            // 무리: 종류는 2.5 m 얼룩으로 모이고 드문 맨자리가 남는다
            if noise(x, z, 2.0, 1181) < 0.28 {
                continue;
            }
            let pick = noise(x, z, 2.5, 1182) + (rng.next() - 0.5) * 0.25;
            let kind = if wet { if pick < 0.55 { 0 } else { 1 } } else if pick < 0.40 { 1 } else if pick < 0.62 { 2 } else { 3 };
            let Some(list) = heights_of.get(kind).filter(|h| !h.is_empty()) else { continue };
            let variant = (rng.next() * list.len() as f32) as usize % list.len();
            if list[variant] <= 0.0 {
                continue;
            }
            let (low, high) = SHORE_M[kind.min(3)];
            let s = (low + (high - low) * rng.next()) / list[variant];
            let y = land.height(x, z) - 0.02;
            let (yaw, a, b, c) = (rng.next() * std::f32::consts::TAU, rng.next(), rng.next(), rng.next());
            push(&mut out[kind], variant, s, yaw, Vector3::new(x, y, z), [a, b, c], 60.0);
        }
    }
    out
}

/// 마름 무리: 9 m 눈금에 흔들어 찍은 지름 2~6 m 얼룩(빽빽), 얼룩 사이는 트인 물. 물가 3~25 m.
/// 자라풀(1)과 생이가래(2)는 물가 1~4 m 의 작은 무리. heights_of 는 [마름, 자라풀, 생이가래]
pub fn mats(land: &Land, chunk: (i32, i32), seed: i64, heights_of: &[Vec<f32>]) -> Vec<Vec<f32>> {
    let mut out = vec![Vec::new(); heights_of.len()];
    let (ox, oz) = (-1024.0 + chunk.0 as f32 * CHUNK, -1024.0 + chunk.1 as f32 * CHUNK);
    // (종류, 눈금, 뽑힐 몫, 반지름, 포기 사이, 물가에서, 크기)
    let sets: [Set; 3] = [
        (0, 9.0, 0.55, (1.0, 3.0), 0.46, (3.0, 25.0), (0.85, 1.25)),
        (1, 7.0, 0.22, (0.5, 1.2), 0.5, (0.8, 4.0), (0.7, 1.0)),
        (2, 6.0, 0.25, (0.4, 1.0), 0.55, (0.6, 3.5), (0.4, 0.65)),
    ];
    for &(kind, grid, share, radius, gap, shore_m, size) in &sets {
        let Some(list) = heights_of.get(kind).filter(|h| !h.is_empty()) else { continue };
        let first = |from: f32| ((from - radius.1 * 1.4) / grid).floor() as i64;
        let last = |from: f32| ((from + CHUNK + radius.1 * 1.4) / grid).floor() as i64;
        for gz in first(oz)..=last(oz) {
            for gx in first(ox)..=last(ox) {
                let mut rng = Rng(hash(seed ^ 0x1180 ^ kind as i64, gx, gz) | 1);
                rng.next();
                let (cx, cz) = ((gx as f32 + rng.next()) * grid, (gz as f32 + rng.next()) * grid);
                if rng.next() > share || land.depth(cx, cz) <= 0.15 || touches(land, cx, cz, shore_m.0, false) || !touches(land, cx, cz, shore_m.1, false) {
                    continue;
                }
                let r = radius.0 + (radius.1 - radius.0) * rng.next();
                let m = (r * 1.3 / gap).ceil() as i64;
                for row in -m..=m {
                    for col in -m..=m {
                        let x = cx + (col as f32 + if row % 2 == 0 { 0.0 } else { 0.5 }) * gap + (rng.next() - 0.5) * gap * 0.5;
                        let z = cz + row as f32 * gap * 0.87 + (rng.next() - 0.5) * gap * 0.5;
                        let (variant, s, yaw) = ((rng.next() * list.len() as f32) as usize % list.len(), size.0 + (size.1 - size.0) * rng.next(), rng.next() * std::f32::consts::TAU);
                        let tint = [rng.next(), rng.next(), rng.next()];
                        if x < ox || x >= ox + CHUNK || z < oz || z >= oz + CHUNK {
                            continue;
                        }
                        // 가장자리는 울퉁불퉁하다
                        let d = ((x - cx).powi(2) + (z - cz).powi(2)).sqrt() / (r * (0.7 + 0.6 * noise(x, z, 1.5, 1183)));
                        if d > 1.0 || land.depth(x, z) <= 0.08 {
                            continue;
                        }
                        let y = land.level(x, z) - list[variant] * s * 0.1;
                        push(&mut out[kind], variant, s, yaw, Vector3::new(x, y, z), tint, 90.0);
                    }
                }
            }
        }
    }
    out
}

pub(crate) fn dictionary(lists: Vec<Vec<f32>>) -> VarDictionary {
    let mut out = VarDictionary::new();
    for (k, list) in lists.iter().enumerate() {
        if !list.is_empty() {
            debug_assert!(list.len() % OUT == 0);
            out.set(k as i64, &PackedFloat32Array::from(list.as_slice()));
        }
    }
    out
}

pub(crate) fn heights(kinds: &VarArray) -> Vec<Vec<f32>> {
    kinds.iter_shared().map(|v| v.try_to::<PackedFloat32Array>().map(|a| a.to_vec()).unwrap_or_default()).collect()
}

pub(crate) fn fits(cover: usize, heights: usize, surface: usize) -> bool {
    cover == 513 * 513 && heights == 513 * 513 && surface == 128 * 128
}

#[cfg(test)]
mod tests {
    use super::*;

    /// 서쪽 반(x<0)은 깊이 0.5 m 의 물(바닥 9.5), 물가는 x -2 ~ 2 의 비탈, 동쪽은 마른 땅 11 m
    fn land() -> (Vec<u8>, Vec<f32>, Vec<f32>) {
        let cover: Vec<u8> = (0..513 * 513).map(|k| if k % 513 < 256 { 1 } else { 7 }).collect();
        let heights: Vec<f32> = (0..513 * 513).map(|k| if k % 513 < 256 { 9.5 } else { 10.6 }).collect();
        let surface: Vec<f32> = (0..128 * 128).map(|k| if k % 128 < 64 { 10.0 } else { f32::NAN }).collect();
        (cover, heights, surface)
    }

    #[test]
    fn shore_grass_only_by_the_water_in_the_view_and_low() {
        let (cover, heights, surface) = land();
        let land = Land { cover: &cover, heights: &heights, surface: &surface };
        let kinds = vec![vec![2.0, 3.0], vec![0.3], vec![1.0], vec![0.6]];
        // 서쪽(-x)을 보는 창
        let views = [20.0, 32.0, -1.0, 0.0, 6.0, 0.18, 75.0];
        let got = [shore(&land, (15, 16), 5, &views, &kinds), shore(&land, (16, 16), 5, &views, &kinds)];
        let all: Vec<(usize, f32, f32, f32)> = got.iter().flat_map(|g| g.iter().enumerate().flat_map(|(k, l)| l.as_chunks::<OUT>().0.iter().map(move |i| (k, i[10], i[12], i[5] * [2.0, 0.3, 1.0, 0.6][k] * 1.0)))).collect();
        assert!(all.len() > 60, "{}", all.len());
        for &(k, x, z, tall) in &all {
            assert!(x > -10.0 && x < 4.0 && (z - 32.0).abs() < 25.0, "물가 밖 {x} {z}");
            // 줄은 모양이 둘이라 큰 모양(3 m)은 1.5 배까지 셈에 든다
            assert!(tall <= if k == 0 { SHORE_TOP_M } else { SHORE_TOP_M + 0.01 }, "키 {k} {tall}");
        }
        assert_eq!(got[0], shore(&land, (15, 16), 5, &views, &kinds));
        assert!(shore(&land, (16, 20), 5, &views, &kinds).iter().all(Vec::is_empty));
    }

    #[test]
    fn mats_are_patches_off_the_shore_with_open_water_between() {
        let (cover, heights, surface) = land();
        let land = Land { cover: &cover, heights: &heights, surface: &surface };
        let kinds = vec![vec![0.04; 6], vec![0.05; 3], vec![0.006; 3]];
        let got = mats(&land, (15, 16), 9, &kinds);
        let marum: Vec<(f32, f32)> = got[0].as_chunks::<OUT>().0.iter().map(|i| (i[10], i[12])).collect();
        assert!(marum.len() > 150, "{}", marum.len());
        assert!(marum.iter().all(|&(x, _)| x < -0.5 && x > -31.0), "물가 밖이나 너무 먼 곳");
        assert!(!got[1].is_empty() && got[1].as_chunks::<OUT>().0.iter().all(|i| i[10] > -8.0), "자라풀이 물가 안쪽이 아님");
        // 빽빽한 얼룩과 트인 물: 2 m 칸으로 보면 빈 칸이 많고 찬 칸은 여럿이 모여 있다
        let mut cells = std::collections::HashMap::new();
        for &(x, z) in &marum {
            *cells.entry(((x / 2.0).floor() as i64, (z / 2.0).floor() as i64)).or_insert(0) += 1;
        }
        let band = 14 * 32;
        assert!(cells.len() * 10 < band * 6, "틈이 없음 {}", cells.len());
        assert!(marum.len() / cells.len() >= 5, "얼룩이 성김 {} {}", marum.len(), cells.len());
    }
}
