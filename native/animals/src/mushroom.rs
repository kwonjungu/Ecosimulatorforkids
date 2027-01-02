//! t80 버섯 후보. 16 m 칸마다 늘 같은 자리. 땅이 되는지(바위, 자갈, 모래, 길, 물)는 GDScript 가 가려 첫 번째로 되는 후보를 쓴다.
//! 숲 평균 100m2 당 0.25무리: 죽은 나무에 0.10, 흙과 낙엽에 0.15. 자리가 없으면 덜 난다.

#[cfg(test)]
const STRIDE: usize = 9; // 무리, 갈래, 모양, x, y(NaN 은 땅), z, 방향, 크기, 몫(0~1)
pub const CELL: f32 = 16.0;
const COPRINUS: u8 = 0;
const PUFFBALL: u8 = 1;
const PARASOL: u8 = 2;
const SUILLUS: u8 = 3;
const SULPHUR: u8 = 4;
const CLOUD: u8 = 5;
const SPLIT: u8 = 6;
const TRIES: usize = 6;

fn hash(x: i32, z: i32, n: u32) -> f32 {
    let mut h = (x as u32).wrapping_mul(0x8da6_b343) ^ (z as u32).wrapping_mul(0xd816_3841) ^ n.wrapping_mul(0xcb1a_b31f) ^ 0x80;
    h ^= h >> 15;
    h = h.wrapping_mul(0x2c1b_3c6d);
    h ^= h >> 12;
    h = h.wrapping_mul(0x297a_2d39);
    h ^= h >> 15;
    (h >> 8) as f32 / (1u32 << 24) as f32
}

/// 기댓값 mean 을 칸마다 정수로
fn count(mean: f32, roll: f32) -> usize {
    mean.floor() as usize + usize::from(roll < mean.fract())
}

/// wood: [x, y, z, nx, nz, 그루터기면 1], trees: [x, z, 소나무면 1]
pub fn clumps(cx: i32, cz: i32, wood: &[[f32; 6]], trees: &[[f32; 3]], after_rain: bool) -> Vec<f32> {
    let mut out = Vec::new();
    let (x0, z0) = (cx as f32 * CELL, cz as f32 * CELL);
    let mut group = 0.0f32;
    let area = CELL * CELL / 100.0;
    for g in 0..count(0.10 * area, hash(cx, cz, 1)) {
        if wood.is_empty() {
            break;
        }
        let n = 10 + g as u32 * 8;
        let w = wood[(hash(cx, cz, n) * wood.len() as f32) as usize % wood.len()];
        let r = hash(cx, cz, n + 1);
        let kind = if w[5] > 0.5 {
            if r < 0.6 { SULPHUR } else { CLOUD }
        } else if r < 0.55 {
            CLOUD
        } else if r < 0.9 {
            SPLIT
        } else {
            SULPHUR
        };
        let shape = f32::from(hash(cx, cz, n + 2) < 0.5);
        let yaw = if kind == SULPHUR { hash(cx, cz, n + 3) * std::f32::consts::TAU } else { w[3].atan2(w[4]) };
        out.extend_from_slice(&[group, f32::from(kind), shape, w[0], w[1], w[2], yaw, 0.85 + 0.3 * hash(cx, cz, n + 4), hash(cx, cz, n + 5)]);
        group += 1.0;
    }
    let mean = 0.15 * area * if after_rain { 1.6 } else { 1.0 };
    let pines: Vec<&[f32; 3]> = trees.iter().filter(|t| t[2] > 0.5 && t[0] >= x0 && t[0] < x0 + CELL && t[1] >= z0 && t[1] < z0 + CELL).collect();
    for g in 0..count(mean, hash(cx, cz, 2)) {
        let share = hash(cx, cz, 40 + g as u32);
        for t in 0..TRIES {
            let n = 100 + (g * TRIES + t) as u32 * 8;
            let r = hash(cx, cz, n + 2);
            // 소나무가 있는 칸은 앞의 두 후보를 줄기 곁에 둔다
            let (x, z) = if t < 2 && !pines.is_empty() && share < 0.4 {
                let p = pines[(hash(cx, cz, n) * pines.len() as f32) as usize % pines.len()];
                let a = hash(cx, cz, n + 1) * std::f32::consts::TAU;
                let d = 0.8 + 2.4 * hash(cx, cz, n + 6);
                (p[0] + a.cos() * d, p[1] + a.sin() * d)
            } else {
                (x0 + hash(cx, cz, n) * CELL, z0 + hash(cx, cz, n + 1) * CELL)
            };
            let near = |within: f32, pine: bool| trees.iter().any(|p| (!pine || p[2] > 0.5) && (p[0] - x).powi(2) + (p[1] - z).powi(2) < within * within);
            let kind = if near(3.5, true) {
                if r < 0.35 { SUILLUS } else if r < 0.7 { PUFFBALL } else { PARASOL }
            } else if near(6.0, false) {
                if r < 0.55 { PUFFBALL } else { PARASOL }
            } else if r < if after_rain { 0.7 } else { 0.55 } {
                COPRINUS
            } else {
                PARASOL
            };
            let shape = f32::from(hash(cx, cz, n + 3) < 0.5);
            out.extend_from_slice(&[group, f32::from(kind), shape, x, f32::NAN, z, hash(cx, cz, n + 4) * std::f32::consts::TAU, 0.8 + 0.35 * hash(cx, cz, n + 5), share]);
        }
        group += 1.0;
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rare_same_every_time_and_suillus_only_by_pines() {
        let mut groups = 0.0;
        for c in 0..1000 {
            let (cx, cz) = (c % 40, c / 40);
            let (x0, z0) = (cx as f32 * CELL, cz as f32 * CELL);
            let trees = [[x0 + 5.0, z0 + 5.0, 1.0], [x0 + 11.0, z0 + 11.0, 0.0]];
            let wood = [[x0 + 8.0, 0.3, z0 + 8.0, 1.0, 0.0, 0.0], [x0 + 2.0, 0.4, z0 + 12.0, 0.0, 1.0, 1.0]];
            let a = clumps(cx, cz, &wood, &trees, false);
            assert_eq!(a.iter().map(|v| v.to_bits()).collect::<Vec<_>>(), clumps(cx, cz, &wood, &trees, false).iter().map(|v| v.to_bits()).collect::<Vec<_>>());
            let mut last = -1.0;
            for row in a.as_chunks::<STRIDE>().0 {
                if row[0] != last {
                    last = row[0];
                    groups += 1.0;
                }
                if row[1] == f32::from(SUILLUS) {
                    assert!(trees.iter().any(|t| t[2] > 0.5 && (t[0] - row[3]).hypot(t[1] - row[5]) < 4.0));
                }
            }
        }
        let per = groups / (1000.0 * CELL * CELL / 100.0);
        assert!((0.22..0.28).contains(&per), "{per}");
        assert!(clumps(0, 0, &[], &[], false).len() / STRIDE <= TRIES);
    }
}
