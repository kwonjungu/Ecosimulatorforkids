//! 산 위 숲의 자리(t78). 능선 칸에 2.9m 간격으로 흔들어 세운 나무 목록. 가까운 숲과 먼 갓이 같은 목록을 읽는다.
//! 확정값: plans/korea/experts_0101/FINAL.md (12그루/100m2, 남 5m, 북 7m, 정상부 4m, 길·암반 0).
//! 자리는 눈금 번호의 해시로만 정해져, 어느 네모를 먼저 물어도 같다.

/// 나무 하나: [x, z, 갈래(0 소나무, 1 넓은잎, 2 굽은 소나무), 모양, 키 m, 갓 반지름 m, 돌림]
pub const STRIDE: usize = 7;
const STEP: f32 = 2.9;
const RIDGE: u8 = 5;
const HALF: f32 = 1024.0;
const TRUNK_FROM_PATH: f32 = 1.5; // 길 가운데에서 줄기까지(1.2m + 줄기 굵기)

pub struct Ground<'a> {
    pub heights: &'a [f32],
    pub size: usize,
    pub cell: f32,
    pub biomes: &'a [u8],
    pub biome_size: usize,
    pub biome_cell: f32,
    /// 길 선분 [x0, z0, x1, z1]
    pub paths: &'a [[f32; 4]],
    /// 비우는 동그라미 [x, z, 반지름]
    pub clears: &'a [[f32; 3]],
    /// t90 종까지 나눈다(3 소사나무, 4 다른 넓은잎). 옛 GDScript 는 갈래 0~2만 받는다
    pub species: bool,
    /// t85 팥배나무를 갈래 5 로 낸다(북 10%, 정상 5%). 받을 줄 아는 GDScript 만 켠다
    pub rowan: bool,
    /// t85 때죽나무를 갈래 6 으로 낸다("기타" 몫의 절반). 받을 줄 아는 GDScript 만 켠다
    pub styrax: bool,
}

impl Ground<'_> {
    /// 거친 격자를 두 번 곧게 이은 높이. 비탈 방향과 마루 찾기에만 쓴다
    pub fn height(&self, x: f32, z: f32) -> f32 {
        if self.size < 2 {
            return 0.0;
        }
        let at = |v: f32| ((v + HALF) / self.cell - 0.5).clamp(0.0, (self.size - 1) as f32 - 0.001);
        let (u, v) = (at(x), at(z));
        let (i, j) = (u as usize, v as usize);
        let (a, b) = (u - i as f32, v - j as f32);
        let h = |i: usize, j: usize| self.heights[j * self.size + i];
        (h(i, j) * (1.0 - a) + h(i + 1, j) * a) * (1.0 - b) + (h(i, j + 1) * (1.0 - a) + h(i + 1, j + 1) * a) * b
    }

    pub fn ridge(&self, x: f32, z: f32) -> bool {
        self.biome(x, z) == Some(RIDGE)
    }

    /// 그 자리의 지대 번호(biomes.gd 의 차례). 섬 밖이면 None
    pub fn biome(&self, x: f32, z: f32) -> Option<u8> {
        let (i, j) = (((x + HALF) / self.biome_cell).floor(), ((z + HALF) / self.biome_cell).floor());
        if i < 0.0 || j < 0.0 || i >= self.biome_size as f32 || j >= self.biome_size as f32 {
            return None;
        }
        Some(self.biomes[j as usize * self.biome_size + i as usize])
    }

    fn slope(&self, x: f32, z: f32) -> (f32, f32) {
        let e = 12.0;
        ((self.height(x + e, z) - self.height(x - e, z)) / (2.0 * e), (self.height(x, z + e) - self.height(x, z - e)) / (2.0 * e))
    }

    /// 능선 마루(양옆이 낮은 좁은 띠)와 절벽: 바위가 드러나는 곳
    pub fn bare(&self, x: f32, z: f32) -> bool {
        let (gx, gz) = self.slope(x, z);
        if (gx * gx + gz * gz).sqrt() > 0.75 {
            return true;
        }
        let h = self.height(x, z);
        const D: f32 = 14.0;
        [(1.0, 0.0), (0.0, 1.0), (0.7, 0.7), (0.7, -0.7)].iter().any(|(ax, az): &(f32, f32)| {
            h - self.height(x + ax * D, z + az * D) > 2.2 && h - self.height(x - ax * D, z - az * D) > 2.2
        })
    }

    fn on_path(&self, x: f32, z: f32) -> bool {
        let near = |s: &[f32; 4]| {
            let (dx, dz) = (s[2] - s[0], s[3] - s[1]);
            let len = dx * dx + dz * dz;
            let t = if len > 0.0 { (((x - s[0]) * dx + (z - s[1]) * dz) / len).clamp(0.0, 1.0) } else { 0.0 };
            let (px, pz) = (s[0] + dx * t - x, s[1] + dz * t - z);
            px * px + pz * pz < TRUNK_FROM_PATH * TRUNK_FROM_PATH
        };
        self.paths.iter().any(near) || self.clears.iter().any(|c| (c[0] - x).powi(2) + (c[1] - z).powi(2) < c[2] * c[2])
    }
}

fn hash(i: i32, j: i32, k: u32) -> f32 {
    let mut h = (i as u32).wrapping_mul(0x9E37_79B1) ^ (j as u32).wrapping_mul(0x85EB_CA77) ^ k.wrapping_mul(0xC2B2_AE3D);
    h ^= h >> 15;
    h = h.wrapping_mul(0x2C1B_3C6D);
    h ^= h >> 12;
    h = h.wrapping_mul(0x297A_2D39);
    h ^= h >> 15;
    (h >> 8) as f32 / 16_777_216.0
}

/// 눈금 (i, j) 의 나무. 없으면 None
fn tree(ground: &Ground, i: i32, j: i32) -> Option<[f32; STRIDE]> {
    let x = (i as f32 + 0.5) * STEP + (hash(i, j, 1) - 0.5) * 1.8;
    let z = (j as f32 + 0.5) * STEP + (hash(i, j, 2) - 0.5) * 1.8;
    if !ground.ridge(x, z) || ground.on_path(x, z) {
        return None;
    }
    let (gx, gz) = ground.slope(x, z);
    let steep = (gx * gx + gz * gz).sqrt();
    let pick = hash(i, j, 3);
    let bare = ground.bare(x, z);
    if bare && hash(i, j, 4) > 0.08 {
        return None; // 너럭바위 틈에는 키 작은 소나무만 드문드문
    }
    // 내리막이 +z(해 쪽, 남)면 남쪽 비탈
    let south = if steep > 0.001 { -gz / steep } else { 0.0 };
    let (kind, height) = if bare {
        (2.0, 2.2)
    } else if steep < 0.18 {
        (if pick < 0.25 { 2.0 } else { 1.0 }, 4.0) // 정상부: 소사(모델 전에는 넓은잎) 55, 소나무 25, 신갈 20
    } else if south > 0.25 {
        (if pick < 0.55 { 0.0 } else { 1.0 }, 5.0)
    } else if south < -0.25 {
        (if pick < 0.10 { 0.0 } else { 1.0 }, 7.0)
    } else {
        (if pick < 0.33 { 0.0 } else { 1.0 }, 6.0)
    };
    // t90: 능선 나무 표(plans/korea/experts_0101/FINAL.md). 0 소나무, 1 신갈, 2 굽은 소나무, 3 소사, 4 다른 넓은잎
    let kind = if !ground.species || bare {
        kind
    } else {
        let table: [(f32, f32); 4] = if steep < 0.18 {
            [(0.55, 3.0), (0.80, 2.0), (0.95, 1.0), (1.0, if ground.rowan { 5.0 } else { 1.0 })]
        } else if south > 0.25 {
            [(0.55, 0.0), (0.80, 1.0), (0.95, 3.0), (1.0, 4.0)]
        } else if south < -0.25 {
            [(0.55, 1.0), (0.80, 3.0), (0.90, if ground.rowan { 5.0 } else { 4.0 }), (1.0, 4.0)]
        } else {
            [(0.40, 0.0), (0.70, 1.0), (0.88, 3.0), (1.0, 4.0)]
        };
        let kind = table.iter().find(|row| pick < row.0).map_or(1.0, |row| row.1);
        // "기타" 가운데 절반은 때죽. 나무를 더 세우지 않아 자리와 번호가 그대로다
        if ground.styrax && kind == 4.0 && hash(i, j, 9) < 0.5 { 6.0 } else { kind }
    };
    let tall = height * (0.85 + 0.3 * hash(i, j, 5));
    // 위에서 본 갓이 85~90% 가 되게 우리 모델로 재서 맞춘 반지름(남쪽 소나무는 갓 속이 성기다)
    let spread = if south > 0.25 { 2.45 } else { 2.15 };
    let crown = if bare { 1.1 } else { spread * (0.85 + 0.3 * hash(i, j, 6)) };
    Some([x, z, kind, (hash(i, j, 7) * 5.0).floor(), tall, crown, hash(i, j, 8) * std::f32::consts::TAU])
}

/// 네모 [x0, x0+w) x [z0, z0+d) 안의 나무
pub fn trees(ground: &Ground, x0: f32, z0: f32, w: f32, d: f32) -> Vec<f32> {
    let mut out = Vec::new();
    let (a, b) = (((x0 - 1.0) / STEP).floor() as i32 - 1, ((x0 + w + 1.0) / STEP).ceil() as i32);
    let (c, e) = (((z0 - 1.0) / STEP).floor() as i32 - 1, ((z0 + d + 1.0) / STEP).ceil() as i32);
    for j in c..=e {
        for i in a..=b {
            if let Some(t) = tree(ground, i, j) {
                if t[0] >= x0 && t[0] < x0 + w && t[1] >= z0 && t[1] < z0 + d {
                    out.extend_from_slice(&t);
                }
            }
        }
    }
    out
}

/// 섬 전체의 먼 갓: 같은 나무 목록을 bin m 칸으로 묶은 [x, z, 키, 반지름, 소나무 몫]
pub fn crowns(ground: &Ground, bin: f32) -> Vec<f32> {
    let mut out = Vec::new();
    let n = (ground.biome_size as f32 * ground.biome_cell / bin).ceil() as i32;
    let paths_free = Ground { paths: &[], clears: &[], ..*ground };  // 먼 갓은 길 틈이 보이지 않는다
    for bj in 0..n {
        for bi in 0..n {
            let (x0, z0) = (bi as f32 * bin - HALF, bj as f32 * bin - HALF);
            if !ground.ridge(x0 + bin * 0.5, z0 + bin * 0.5) && !ground.ridge(x0, z0) {
                continue;
            }
            let list = trees(&paths_free, x0, z0, bin, bin);
            let count = list.len() / STRIDE;
            if count == 0 {
                continue;
            }
            let (mut x, mut z, mut tall, mut pine) = (0.0, 0.0, 0.0, 0.0);
            for t in list.as_chunks::<STRIDE>().0 {
                x += t[0];
                z += t[1];
                tall += t[4];
                pine += if t[2] == 0.0 || t[2] == 2.0 { 1.0 } else { 0.0 };
            }
            let c = count as f32;
            // 갓 넓이의 합과 같은 동그라미(칸보다 조금 크게까지)
            let radius = (1.9 * c.sqrt()).min(bin * 0.75);
            out.extend_from_slice(&[x / c, z / c, tall / c, radius, pine / c]);
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    // 동서로 긴 산: 마루는 z = 0, 남(+z)과 북으로 내려간다
    fn hill() -> (Vec<f32>, Vec<u8>) {
        let mut heights = vec![0.0; 128 * 128];
        for j in 0..128 {
            for i in 0..128 {
                let z = (j as f32 + 0.5) * 16.0 - HALF;
                heights[j * 128 + i] = 200.0 - z.abs() * 0.4;
            }
        }
        (heights, vec![RIDGE; 128 * 128])
    }

    #[test]
    fn density_heights_paths_and_order() {
        let (heights, biomes) = hill();
        let paths = [[-100.0, 101.0, 100.0, 101.0]];
        let g = Ground { heights: &heights, size: 128, cell: 16.0, biomes: &biomes, biome_size: 128, biome_cell: 16.0, paths: &paths, clears: &[], species: false, rowan: false, styrax: false };
        let south = trees(&g, -50.0, 60.0, 100.0, 100.0);
        let north = trees(&g, -50.0, -160.0, 100.0, 100.0);
        let per = north.len() as f32 / STRIDE as f32 / 100.0;
        assert!((11.0..13.0).contains(&per), "100m2 에 {per}");
        let mean = |v: &[f32]| v.as_chunks::<STRIDE>().0.iter().map(|t| t[4]).sum::<f32>() / (v.len() / STRIDE) as f32;
        assert!((mean(&south) - 5.0).abs() < 0.3 && (mean(&north) - 7.0).abs() < 0.4, "남 {} 북 {}", mean(&south), mean(&north));
        assert!(south.as_chunks::<STRIDE>().0.iter().all(|t| (t[1] - 101.0).abs() >= 1.2), "길 위의 줄기");
        // 마루에는 거의 없다
        assert!(g.bare(0.0, 0.0) && !g.bare(0.0, 100.0));
        // t90 종 비율: 남쪽은 소나무 55·소사 15, 북쪽은 신갈 55·소사 25. 종을 나눠도 자리는 같다
        let mixed = Ground { species: true, ..g };
        let share = |v: &[f32], kind: f32| v.as_chunks::<STRIDE>().0.iter().filter(|t| t[2] == kind).count() as f32 / (v.len() / STRIDE) as f32;
        let (s2, n2) = (trees(&mixed, -50.0, 60.0, 100.0, 100.0), trees(&mixed, -50.0, -160.0, 100.0, 100.0));
        assert_eq!(s2.len(), south.len());
        assert!((share(&s2, 0.0) - 0.55).abs() < 0.05 && (share(&s2, 3.0) - 0.15).abs() < 0.04, "남 소나무 {} 소사 {}", share(&s2, 0.0), share(&s2, 3.0));
        assert!((share(&n2, 1.0) - 0.55).abs() < 0.05 && (share(&n2, 3.0) - 0.25).abs() < 0.05, "북 신갈 {} 소사 {}", share(&n2, 1.0), share(&n2, 3.0));
        // t85 팥배나무: 북 10%, 남 0. 자리는 그대로
        let rowan = Ground { rowan: true, ..mixed };
        let (s3, n3) = (trees(&rowan, -50.0, 60.0, 100.0, 100.0), trees(&rowan, -50.0, -160.0, 100.0, 100.0));
        assert_eq!(n3.len(), north.len());
        assert!((share(&n3, 5.0) - 0.10).abs() < 0.03 && share(&s3, 5.0) == 0.0, "북 팥배 {}", share(&n3, 5.0));
        // t85 때죽: "기타"의 절반, 자리는 그대로
        let with = Ground { styrax: true, ..rowan };
        let s4 = trees(&with, -50.0, 60.0, 100.0, 100.0);
        assert_eq!(s4.len(), south.len());
        assert!((share(&s4, 6.0) - 0.025).abs() < 0.015 && (share(&s4, 6.0) + share(&s4, 4.0) - share(&s3, 4.0)).abs() < 1e-6, "남 때죽 {}", share(&s4, 6.0));
        // 네모를 나눠 물어도 같은 나무
        let parts = trees(&g, -50.0, -160.0, 50.0, 100.0).len() + trees(&g, 0.0, -160.0, 50.0, 100.0).len();
        assert_eq!(parts, north.len());
    }
}
