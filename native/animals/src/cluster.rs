// 흩뿌림의 뒤처리(01-02 판정 3번): 풀은 6~15 m 무늬로 0.25~1.6배, 풀과 나무의 크기는 자리마다 흔든다.
// 난수를 쓰지 않고 자리 해시만 쓰므로 앞의 나무 자리와 차례는 그대로다.

#[cfg(test)]
pub const GRASS: u8 = 0;
pub const TREE: u8 = 1;
/// 숲 가장자리 띠의 풀: 더 빽빽하고 크게
pub const EDGE_GRASS: u8 = 2;
/// 결과 한 줄: [원본 번호, dx, dz, 크기 배수]
pub const STRIDE: usize = 4;

fn hash(x: i32, z: i32, salt: u32) -> f32 {
    let mut h = (x as u32).wrapping_mul(0x27d4_eb2d) ^ (z as u32).wrapping_mul(0x1656_67b1) ^ salt.wrapping_mul(0x9e37_79b9);
    h = (h ^ (h >> 15)).wrapping_mul(0x85eb_ca6b);
    h ^= h >> 13;
    h = h.wrapping_mul(0xc2b2_ae35);
    (h ^ (h >> 16)) as f32 / u32::MAX as f32
}

/// 10 m 값 잡음에 4 m 를 조금 얹은 풀 밀도 배수
pub fn density(x: f32, z: f32) -> f32 {
    let value = |cell: f32, salt: u32| {
        let (gx, gz) = (x / cell, z / cell);
        let (ix, iz) = (gx.floor() as i32, gz.floor() as i32);
        let smooth = |t: f32| t * t * (3.0 - 2.0 * t);
        let (fx, fz) = (smooth(gx - ix as f32), smooth(gz - iz as f32));
        let a = hash(ix, iz, salt) + (hash(ix + 1, iz, salt) - hash(ix, iz, salt)) * fx;
        let b = hash(ix, iz + 1, salt) + (hash(ix + 1, iz + 1, salt) - hash(ix, iz + 1, salt)) * fx;
        a + (b - a) * fz
    };
    let v = value(10.0, 91) * 0.75 + value(4.0, 92) * 0.25;
    0.25 + 1.35 * ((v - 0.5) * 2.0 + 0.5).clamp(0.0, 1.0)
}

/// points 는 [x, z] 를 이어 붙인 것, classes 는 자리마다 GRASS·TREE·EDGE_GRASS
pub fn apply(points: &[f32], classes: &[u8]) -> Vec<f32> {
    let mut out = Vec::with_capacity(classes.len() * STRIDE);
    for (i, (p, &class)) in points.as_chunks::<2>().0.iter().zip(classes).enumerate() {
        let (ix, iz) = ((p[0] * 100.0).round() as i32, (p[1] * 100.0).round() as i32);
        let roll = |salt: u32| hash(ix, iz, salt);
        if class == TREE {
            // 규칙 표의 0.85~1.15 에 곱해 0.75~1.30 이 된다
            out.extend_from_slice(&[i as f32, 0.0, 0.0, 0.88 + 0.25 * roll(1)]);
            continue;
        }
        let edge = class == EDGE_GRASS;
        let many = (density(p[0], p[1]) * if edge { 1.3 } else { 1.0 }).min(1.6);
        // 빽빽한 곳은 키도 크고 성긴 곳은 낮다: 덤불풀은 서로 겹쳐 수만으로는 무늬가 안 보인다
        let tall = 0.68 + 0.62 * (density(p[0], p[1]) - 0.25) / 1.35;
        let size = |r: f32| (tall * (0.88 + 0.24 * r) * if edge { 1.12 } else { 1.0 }).clamp(0.6, 1.4);
        if many >= 1.0 || roll(2) < many {
            out.extend_from_slice(&[i as f32, 0.0, 0.0, size(roll(3))]);
        }
        if roll(4) < many - 1.0 {
            let (turn, far) = (roll(5) * std::f32::consts::TAU, 0.4 + 0.6 * roll(6));
            out.extend_from_slice(&[i as f32, turn.cos() * far, turn.sin() * far, size(roll(7))]);
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn patches_swing_and_trees_keep_their_places() {
        let points: Vec<f32> = (0..200).flat_map(|i| (0..200).flat_map(move |j| [i as f32, j as f32])).collect();
        let classes = vec![GRASS; 40000];
        let out = apply(&points, &classes);
        let total = out.len() / STRIDE;
        assert!((32000..44000).contains(&total), "풀 {total}");
        let d: Vec<f32> = (0..40000).map(|k| density((k % 200) as f32, (k / 200) as f32)).collect();
        assert!(d.iter().all(|v| (0.25..=1.6001).contains(v)));
        assert!(d.iter().filter(|&&v| v < 0.5).count() > 2000 && d.iter().filter(|&&v| v > 1.35).count() > 2000, "무늬가 고르다");
        let trees = apply(&points[..2000], &[TREE; 1000]);
        assert_eq!(trees.len(), 1000 * STRIDE);
        assert!(trees.as_chunks::<STRIDE>().0.iter().enumerate().all(|(i, r)| r[0] == i as f32 && r[1] == 0.0 && r[2] == 0.0 && (0.88..=1.13).contains(&r[3])));
    }
}
