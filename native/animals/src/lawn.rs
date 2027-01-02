//! t119 발밑의 짧은 풀. 2 m 칸마다 늘 같은 포기. 땅 높이와 풀 몫은 GDScript 가 땅 메시의 4 m 네모에서 읽어 준다.

pub const CELL: f32 = 2.0;
#[cfg(test)]
const STRIDE: usize = 6; // x, y, z, 방향, 키, 갈래(0 푸른, 1 마른, 2 넓은 잎)
const GRID_X: usize = 7;
const GRID_Z: usize = 6;
const LEAVES: usize = 2;
const PATH_HALF: f32 = 1.0;

fn hash(x: i32, z: i32, n: u32) -> f32 {
    let mut h = (x as u32).wrapping_mul(0x8da6_b343) ^ (z as u32).wrapping_mul(0xd816_3841) ^ n.wrapping_mul(0xcb1a_b31f) ^ 0x119;
    h ^= h >> 15;
    h = h.wrapping_mul(0x2c1b_3c6d);
    h ^= h >> 12;
    h = h.wrapping_mul(0x297a_2d39);
    h ^= h >> 15;
    (h >> 8) as f32 / (1u32 << 24) as f32
}

/// 땅 메시의 두 세모(00-10-01, 10-11-01)를 따라 섞는다. v: 00, 10, 01, 11
fn on_quad(v: &[f32], u: f32, w: f32) -> f32 {
    if u + w <= 1.0 {
        v[0] + (v[1] - v[0]) * u + (v[2] - v[0]) * w
    } else {
        v[3] + (v[2] - v[3]) * (1.0 - u) + (v[1] - v[3]) * (1.0 - w)
    }
}

fn near_path(x: f32, z: f32, paths: &[[f32; 2]]) -> bool {
    paths.as_chunks::<2>().0.iter().any(|s| {
        let (ax, az, dx, dz) = (s[0][0], s[0][1], s[1][0] - s[0][0], s[1][1] - s[0][1]);
        let len = dx * dx + dz * dz;
        let t = if len > 0.0 { (((x - ax) * dx + (z - az) * dz) / len).clamp(0.0, 1.0) } else { 0.0 };
        (x - ax - dx * t).hypot(z - az - dz * t) < PATH_HALF
    })
}

/// quad: 이 칸이 든 4 m 네모의 높이 넷, 풀 몫 넷. rocks: [x, z, 반지름], paths: 선분 끝점 쌍
pub fn tufts(cx: i32, cz: i32, quad: &[f32; 8], rocks: &[[f32; 3]], paths: &[[f32; 2]]) -> Vec<f32> {
    let mut out = Vec::new();
    if quad[4..].iter().all(|w| *w < 0.5) {
        return out;
    }
    let (x0, z0) = (cx as f32 * CELL, cz as f32 * CELL);
    let (ox, oz) = (cx.rem_euclid(2) as f32 * CELL, cz.rem_euclid(2) as f32 * CELL);
    for i in 0..GRID_X * GRID_Z + LEAVES {
        let n = i as u32 * 8;
        let leaf = i >= GRID_X * GRID_Z;
        let (dx, dz) = if leaf {
            (hash(cx, cz, n) * CELL, hash(cx, cz, n + 1) * CELL)
        } else {
            (
                ((i % GRID_X) as f32 + hash(cx, cz, n)) * CELL / GRID_X as f32,
                ((i / GRID_X) as f32 + hash(cx, cz, n + 1)) * CELL / GRID_Z as f32,
            )
        };
        let (x, z) = (x0 + dx, z0 + dz);
        let (u, w) = ((ox + dx) / 4.0, (oz + dz) / 4.0);
        let grass = on_quad(&quad[4..], u, w);
        if grass < 0.5 || rocks.iter().any(|r| (x - r[0]).hypot(z - r[1]) < r[2]) || near_path(x, z, paths) {
            continue;
        }
        let kind = if leaf { 2.0 } else if i % 3 == 2 { 1.0 } else { 0.0 };
        let thin = ((grass - 0.5) / 0.15).clamp(0.0, 1.0);
        let tall = (0.03 + 0.06 * hash(cx, cz, n + 2)) * (0.55 + 0.45 * thin);
        out.extend([x, on_quad(&quad[..4], u, w), z, hash(cx, cz, n + 3) * std::f32::consts::TAU, tall.max(0.03), kind]);
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    const FLAT: [f32; 8] = [1.0, 1.0, 1.0, 1.0, 0.8, 0.8, 0.8, 0.8];

    #[test]
    fn same_cell_same_tufts() {
        assert_eq!(tufts(-5, 9, &FLAT, &[], &[]), tufts(-5, 9, &FLAT, &[], &[]));
        assert_ne!(tufts(-5, 9, &FLAT, &[], &[]), tufts(-4, 9, &FLAT, &[], &[]));
    }

    #[test]
    fn share_of_kinds() {
        let out = tufts(0, 0, &FLAT, &[], &[]);
        let of = |k: f32| out.as_chunks::<STRIDE>().0.iter().filter(|t| t[5] == k).count();
        assert_eq!((of(0.0), of(1.0), of(2.0)), (28, 14, 2));
    }

    #[test]
    fn nothing_on_bare_rock_or_path() {
        let bare = [1.0, 1.0, 1.0, 1.0, 0.4, 0.4, 0.4, 0.4];
        assert!(tufts(0, 0, &bare, &[], &[]).is_empty());
        assert!(tufts(0, 0, &FLAT, &[[1.0, 1.0, 3.0]], &[]).is_empty());
        let road = [[-5.0, 1.0], [5.0, 1.0]];
        assert!(tufts(0, 0, &FLAT, &[], &road).is_empty());
    }

    #[test]
    fn follows_the_ground_triangles() {
        let hill = [0.0, 4.0, 0.0, 4.0, 1.0, 1.0, 1.0, 1.0];
        for t in tufts(1, 0, &hill, &[], &[]).as_chunks::<STRIDE>().0 {
            assert!((t[1] - t[0]).abs() < 1e-4);
        }
    }
}
