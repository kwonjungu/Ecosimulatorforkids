//! 숲 무대의 나무와 풀 놓기(t59c): grove/field.gd, trees.gd, grass.gd 의 Rust 판. GDScript 판이 정답지다.
//! 난수와 잡음은 엔진의 것을 작업 스레드에서 만들어 부른다(같은 씨앗이면 같은 값). 노드와 세계 객체는 만지지 않는다.

use godot::classes::{fast_noise_lite, FastNoiseLite, RandomNumberGenerator};
use crate::mushroom;
use crate::summit;
use godot::prelude::*;
use std::collections::{HashMap, HashSet};
use std::f64::consts::{PI, TAU};
use std::thread::JoinHandle;

const OLD_APART: f32 = 28.0;
const KIND_NAMES: [&str; 2] = ["tree_conifer", "tree_broad"];
const GRASS_NAMES: [&str; 4] = ["grass_short", "grass_mid", "grass_tall", "grass_dry"];

fn lerpf(a: f64, b: f64, t: f64) -> f64 {
    a + (b - a) * t
}

fn smoothstep(a: f64, b: f64, v: f64) -> f64 {
    let t = ((v - a) / (b - a)).clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

fn noise(seed: i64, frequency: f32) -> Gd<FastNoiseLite> {
    let mut n = FastNoiseLite::new_gd();
    n.set_noise_type(fast_noise_lite::NoiseType::SIMPLEX_SMOOTH);
    n.set_fractal_type(fast_noise_lite::FractalType::NONE);
    n.set_seed(seed as i32);
    n.set_frequency(frequency);
    n
}

struct Field {
    macro_n: Gd<FastNoiseLite>,
    mid: Gd<FastNoiseLite>,
    micro: Gd<FastNoiseLite>,
    clump_n: Gd<FastNoiseLite>,
    patch_n: Gd<FastNoiseLite>,
    mounds: HashMap<(i64, i64), Vec<[f32; 4]>>,
}

impl Field {
    fn new(seed: i64) -> Field {
        Field {
            macro_n: noise(seed, (1.0_f64 / 22.0) as f32),
            mid: noise(seed + 101, (1.0_f64 / 5.5) as f32),
            micro: noise(seed + 202, (1.0_f64 / 1.2) as f32),
            clump_n: noise(seed + 303, (1.0_f64 / 4.0) as f32),
            patch_n: noise(seed + 404, (1.0_f64 / 11.0) as f32),
            mounds: HashMap::new(),
        }
    }

    fn at(n: &Gd<FastNoiseLite>, x: f64, z: f64) -> f64 {
        n.get_noise_2d(x as f32, z as f32) as f64
    }

    fn clump(&self, x: f64, z: f64, k: f64) -> f64 {
        (Self::at(&self.clump_n, x + 37.0 * k, z - 53.0 * k) * 0.8 + 0.5).clamp(0.0, 1.0)
    }

    fn patch(&self, x: f64, z: f64, k: f64) -> f64 {
        (Self::at(&self.patch_n, x + 71.0 * k, z + 29.0 * k) * 0.8 + 0.5).clamp(0.0, 1.0)
    }

    fn add_mound(&mut self, x: f64, z: f64, h: f64, r: f64) {
        let p = Vector2::new(x as f32, z as f32);
        let key = ((p.x as f64 / 4.0).floor() as i64, (p.y as f64 / 4.0).floor() as i64);
        self.mounds.entry(key).or_default().push([p.x, p.y, h as f32, r as f32]);
    }

    fn height(&self, x: f64, z: f64) -> f64 {
        let mut h = Self::at(&self.macro_n, x, z) * 1.1;
        h += Self::at(&self.mid, x, z) * 0.28;
        h += Self::at(&self.micro, x, z) * 0.055;
        h -= 0.06 * (1.0 - smoothstep(0.5, 1.5, path_dist(x, z)));
        let (cx, cz) = ((x / 4.0).floor() as i64, (z / 4.0).floor() as i64);
        for dx in -1..2 {
            for dz in -1..2 {
                let Some(list) = self.mounds.get(&(cx + dx, cz + dz)) else { continue };
                for m in list {
                    let (mx, mz, mh, mr) = (m[0] as f64, m[1] as f64, m[2] as f64, m[3] as f64);
                    let d = ((x - mx) * (x - mx) + (z - mz) * (z - mz)).sqrt();
                    if d < mr {
                        let t = 1.0 - d / mr;
                        h += mh * t * t;
                    }
                }
            }
        }
        h
    }
}

fn path_x(z: f64) -> f64 {
    2.6 * (0.17 * z + 0.6).sin() + 0.9 * (0.43 * z).sin()
}

fn path_dist(x: f64, z: f64) -> f64 {
    let deriv = 0.442 * (0.17 * z + 0.6).cos() + 0.387 * (0.43 * z).cos();
    (x - path_x(z)).abs() / (1.0 + deriv * deriv).sqrt()
}

fn edge_z(x: f64) -> f64 {
    18.0 + 2.8 * (0.13 * x).sin() + 1.4 * (0.37 * x + 2.0).sin()
}

fn forest(x: f64, z: f64) -> f64 {
    smoothstep(-2.0, 12.0, edge_z(x) - z)
}

#[derive(Clone, Copy)]
struct Tree {
    kind: usize,
    variant: i64,
    basis: Basis,
    custom: Color,
    trunk: f64,
    crown: f64,
    scale: f64,
    young: bool,
    old: bool,
    x: f64,
    z: f64,
    y: f32,
}

struct Blade {
    variant: i64,
    xform: Transform3D,
    custom: Color,
}

#[derive(Default)]
struct Placed {
    trees: Vec<Tree>,
    grass: Vec<Vec<Blade>>,
}

#[derive(Clone)]
struct Order {
    seed: i64,
    radius: f64,
    rect: Rect2,
    /// [종][변종] = (키, 반지름)
    infos: [Vec<(f64, f64)>; 2],
}

fn axis(x: f32, y: f32, z: f32, angle: f64) -> Basis {
    Basis::from_axis_angle(Vector3::new(x, y, z).normalized(), angle as f32)
}

fn scaled(s: f32) -> Basis {
    Basis::from_cols(Vector3::new(s, 0.0, 0.0), Vector3::new(0.0, s, 0.0), Vector3::new(0.0, 0.0, s))
}

fn trees(field: &mut Field, order: &Order) -> (Vec<Tree>, Vec<f32>) {
    let mut rng = RandomNumberGenerator::new_gd();
    rng.set_seed(order.seed as u64);
    let radius = order.radius;
    let count = (PI * radius * radius * 0.14) as i64;
    let mut placed: Vec<Tree> = Vec::new();
    let mut crowns: Vec<f64> = Vec::new();
    let mut scales: Vec<f64> = Vec::new();
    let mut grid: HashMap<(i64, i64), Vec<usize>> = HashMap::new();
    for _ in 0..count {
        let ang = rng.randf_range(0.0, TAU as f32) as f64;
        let dist = (rng.randf() as f64).sqrt() * radius;
        let (x, z) = (ang.cos() * dist, ang.sin() * dist);
        if z > edge_z(x) + 1.0 {
            continue;
        }
        let forest_v = forest(x, z);
        let patch_v = field.patch(x, z, 1.0);
        let d = lerpf(0.024, 0.07, forest_v) * lerpf(0.7, 1.25, patch_v);
        if rng.randf() as f64 > d / 0.14 * 1.55 {
            continue;
        }
        let pd = path_dist(x, z);
        if pd < 1.55 {
            continue;
        }
        let young = (rng.randf() as f64) < lerpf(0.45, 0.2, forest_v);
        let scale = if young { rng.randf_range(0.55, 0.75) } else { rng.randf_range(0.86, 1.12) } as f64;
        let (cx, cz) = ((x / 6.0).floor() as i64, (z / 6.0).floor() as i64);
        let near = (cx - 1..cx + 2).any(|gx| {
            (cz - 1..cz + 2).any(|gz| {
                grid.get(&(gx, gz)).is_some_and(|cell| {
                    cell.iter().any(|&i| {
                        let (dx, dz) = (x - placed[i].x, z - placed[i].z);
                        (dx * dx + dz * dz).sqrt() < 1.35 * (scale + scales[i])
                    })
                })
            })
        });
        if near {
            continue;
        }
        let kind = if field.patch(x, z, 2.0) + rng.randf_range(-0.2, 0.2) as f64 > 0.52 { 0 } else { 1 };
        let variant = rng.randi_range(0, 4) as i64;
        let (info_h, info_r) = order.infos[kind].get(variant as usize).copied().unwrap_or((1.0, 1.0));
        let trunk = info_h * scale * if kind == 0 { 0.0165 } else { 0.022 };
        let crown = info_r * scale * 0.82;
        let tilt = if pd < 6.5 && !young {
            let dir = if path_x(z) > x { 1.0 } else { -1.0 };
            axis(0.0, 0.0, 1.0, -dir * rng.randf_range(0.05, 0.13) as f64)
        } else {
            let phi = rng.randf_range(0.0, TAU as f32) as f64;
            let angle = rng.randf_range(0.0, 0.07) as f64;
            Basis::from_axis_angle(Vector3::new(phi.cos() as f32, 0.0, phi.sin() as f32), angle as f32)
        };
        let yaw = rng.randf_range(0.0, TAU as f32) as f64;
        let basis = tilt * axis(0.0, 1.0, 0.0, yaw) * scaled(scale as f32);
        let c0 = rng.randf();
        let c1 = rng.randf();
        grid.entry((cx, cz)).or_default().push(placed.len());
        scales.push(scale);
        crowns.push(crown);
        placed.push(Tree { kind, variant, basis, custom: Color::from_rgba(c0, c1, 0.0, 9.99), trunk, crown, scale, young, old: false, x, z, y: 0.0 });
    }
    let mut kept = grow_old(order.seed, placed, &scales, &mut crowns);
    for t in &kept {
        if (t.x * t.x + t.z * t.z).sqrt() < 45.0 {
            field.add_mound(t.x, t.z, t.trunk * 0.55, t.trunk * 4.5);
        }
    }
    for t in &mut kept {
        t.y = (field.height(t.x, t.z) - 0.02) as f32;
    }
    // 솎인 나무는 그늘도 없으므로 남은 나무만으로 그린다(차례는 놓은 차례 그대로)
    let shade = shade(&kept);
    (kept, shade)
}

/// 수관 그늘 256 x 256 (0.5 m)
fn shade(trees: &[Tree]) -> Vec<f32> {
    let mut out = vec![0.0f32; 256 * 256];
    for t in trees {
        let crown = t.crown;
        if crown <= 0.0 {
            continue;
        }
        let reach = crown * 1.05;
        let low = |v: f64| (((v - reach + 64.0) / 0.5).floor() as i64).max(0);
        let high = |v: f64| (((v + reach + 64.0) / 0.5).floor() as i64).min(255);
        for iz in low(t.z)..=high(t.z) {
            let cz = -64.0 + (iz as f64 + 0.5) * 0.5;
            for ix in low(t.x)..=high(t.x) {
                let cx = -64.0 + (ix as f64 + 0.5) * 0.5;
                let (dx, dz) = (cx - t.x, cz - t.z);
                let q = (dx * dx + dz * dz).sqrt() / crown;
                if q < 1.05 {
                    let factor = 0.85 * (1.0 - smoothstep(0.55, 1.05, q));
                    let at = (iz * 256 + ix) as usize;
                    out[at] = (1.0 - (1.0 - out[at] as f64) * (1.0 - factor)) as f32;
                }
            }
        }
    }
    out
}

fn grow_old(seed: i64, mut placed: Vec<Tree>, scales: &[f64], crowns: &mut [f64]) -> Vec<Tree> {
    let mut rng = RandomNumberGenerator::new_gd();
    rng.set_seed((seed + 9173) as u64);
    let mut order: Vec<usize> = Vec::new();
    for i in 0..placed.len() {
        let at = rng.randi_range(0, order.len() as i32) as usize;
        order.insert(at, i);
    }
    let mut picks: Vec<usize> = Vec::new();
    let mut gone: HashSet<usize> = HashSet::new();
    for i in order {
        let e = placed[i];
        if gone.contains(&i) || e.young || forest(e.x, e.z) < 0.6 || path_dist(e.x, e.z) < 6.5 {
            continue;
        }
        let at = Vector2::new(e.x as f32, e.z as f32);
        if picks.iter().any(|&j| at.distance_to(Vector2::new(placed[j].x as f32, placed[j].z as f32)) < OLD_APART) {
            continue;
        }
        picks.push(i);
        let big = rng.randf_range(1.30, 1.55) as f64;
        let grow = big / e.scale;
        let t = &mut placed[i];
        t.scale = big;
        t.trunk *= grow;
        t.crown *= grow;
        t.basis = t.basis * scaled(grow as f32);
        t.old = true;
        crowns[i] = t.crown;
        for j in 0..placed.len() {
            if j == i || picks.contains(&j) {
                continue;
            }
            let far = at.distance_to(Vector2::new(placed[j].x as f32, placed[j].z as f32)) as f64;
            if far < 1.35 * (big + scales[j]) || (placed[j].young && far < 6.0) {
                gone.insert(j);
                crowns[j] = 0.0;
            }
        }
    }
    placed.into_iter().enumerate().filter(|(i, _)| !gone.contains(i)).map(|(_, t)| t).collect()
}

fn shade_at(shade: &[f32], x: f64, z: f64) -> f64 {
    let ix = ((x + 64.0) / 0.5).floor() as i64;
    let iz = ((z + 64.0) / 0.5).floor() as i64;
    if !(0..256).contains(&ix) || !(0..256).contains(&iz) {
        return forest(x, z) * 0.7;
    }
    shade[(iz * 256 + ix) as usize] as f64
}

/// 줄기 자리: 4 m 칸마다 (x, z, 반지름)
type Trunks = HashMap<(i64, i64), Vec<(f64, f64, f64)>>;

fn grass(field: &Field, shade: &[f32], trunks: &[Tree], order: &Order) -> Vec<Vec<Blade>> {
    let mut rng = RandomNumberGenerator::new_gd();
    rng.set_seed(order.seed as u64);
    let mut trunk_grid = Trunks::new();
    for t in trunks {
        let (ox, oz) = (t.x as f32 as f64, t.z as f32 as f64);
        trunk_grid.entry(((ox / 4.0).floor() as i64, (oz / 4.0).floor() as i64)).or_default().push((ox, oz, t.trunk));
    }
    const FIELD_DENS: [f64; 4] = [11.0, 8.0, 9.0, 8.0];
    const FOREST_DENS: [f64; 4] = [1.8, 1.9, 1.2, 1.0];
    const VARIANTS: [i32; 4] = [4, 4, 4, 5];
    const CLUMP_K: [f64; 4] = [1.2, 0.9, 0.4, 0.3];
    let (x0, z0) = (order.rect.position.x as f64, order.rect.position.y as f64);
    let (w, h) = (order.rect.size.x as f64, order.rect.size.y as f64);
    let mut out = Vec::new();
    for ki in 0..4 {
        let cand = FIELD_DENS[ki].max(FOREST_DENS[ki] * 1.55) * 1.35;
        let step = 1.0 / cand.sqrt();
        let (nx, nz) = ((w / step).ceil() as i64, (h / step).ceil() as i64);
        let mut list = Vec::new();
        for ix in 0..nx {
            let cx = x0 + ix as f64 * step;
            for iz in 0..nz {
                let cz = z0 + iz as f64 * step;
                let x = (cx + rng.randf() as f64 * step).min(x0 + w);
                let z = (cz + rng.randf() as f64 * step).min(z0 + h);
                let pd = path_dist(x, z);
                if pd < 0.55 {
                    continue;
                }
                let f = forest(x, z);
                let sh = shade_at(shade, x, z);
                let cf = match ki {
                    0 => (0.25 + 1.5 * field.clump(x, z, CLUMP_K[ki])).clamp(0.0, 1.35),
                    1 => (0.15 + 1.7 * field.clump(x, z, CLUMP_K[ki])).clamp(0.0, 1.35),
                    2 => smoothstep(0.52, 0.66, field.clump(x, z, CLUMP_K[ki])),
                    _ => smoothstep(0.68, 0.78, field.clump(x, z, CLUMP_K[ki])),
                };
                let sparse = smoothstep(0.60, 0.70, field.patch(x, z, 5.0));
                let mut dens = lerpf(FIELD_DENS[ki], FOREST_DENS[ki] * (1.55 - sh), f) * cf * (1.0 - 0.92 * sparse);
                if pd < 1.2 {
                    dens *= smoothstep(0.55, 1.2, pd);
                    if ki != 0 {
                        dens *= 0.3;
                    }
                }
                if dens <= 0.0 || rng.randf() as f64 > dens / cand {
                    continue;
                }
                let (gx, gz) = ((x / 4.0).floor() as i64, (z / 4.0).floor() as i64);
                let blocked = (-1..2).any(|dx| {
                    (-1..2).any(|dz| trunk_grid.get(&(gx + dx, gz + dz)).is_some_and(|c| c.iter().any(|&(tx, tz, tr)| (x - tx) * (x - tx) + (z - tz) * (z - tz) < tr * tr)))
                });
                if blocked {
                    continue;
                }
                let sc = rng.randf_range(0.65, 1.35) as f64 * lerpf(1.15, 1.0, f);
                let tilt = rng.randf() as f64 * 0.3;
                let phi = rng.randf() as f64 * TAU;
                let rot = rng.randf() as f64 * TAU;
                let tilt_basis = Basis::from_axis_angle(Vector3::new(phi.cos() as f32, 0.0, phi.sin() as f32), tilt as f32);
                let basis = tilt_basis * axis(0.0, 1.0, 0.0, rot) * scaled(sc as f32);
                let xform = Transform3D::new(basis, Vector3::new(x as f32, field.height(x, z) as f32, z as f32));
                let mut r = rng.randf() as f64;
                if ki == 2 || ki == 3 {
                    r *= 0.55;
                }
                let end_dist = if r < 0.08 {
                    55.0
                } else if r < 0.26 {
                    35.0
                } else if r < 0.62 {
                    18.0
                } else {
                    9.0
                };
                let c0 = (field.patch(x, z, 3.0) + rng.randf_range(-0.06, 0.06) as f64).clamp(0.0, 1.0);
                let c1 = rng.randf();
                let custom = Color::from_rgba(c0 as f32, c1, 0.0, (end_dist / 100.0_f64) as f32);
                let variant = rng.randi_range(0, VARIANTS[ki] - 1) as i64;
                list.push(Blade { variant, xform, custom });
            }
        }
        out.push(list);
    }
    out
}

fn compute(order: &Order) -> Placed {
    let mut field = Field::new(order.seed);
    let (trees, shade) = trees(&mut field, order);
    let grass = grass(&field, &shade, &trees, order);
    Placed { trees, grass }
}

fn read_order(seed: i64, radius: f64, rect: Rect2, infos: &VarDictionary) -> Option<Order> {
    let mut out = [Vec::new(), Vec::new()];
    for (k, name) in KIND_NAMES.iter().enumerate() {
        let list = infos.get(*name)?.try_to::<VarArray>().ok()?;
        for v in list.iter_shared() {
            let d = v.try_to::<VarDictionary>().ok()?;
            let number = |key: &str| d.get(key).and_then(|v| v.try_to::<f64>().ok().or_else(|| v.try_to::<i64>().ok().map(|i| i as f64)));
            out[k].push((number("height")?, number("radius")?));
        }
        if out[k].len() < 5 {
            return None;
        }
    }
    Some(Order { seed, radius, rect, infos: out })
}

/// trees.run 의 결과와 같은 모양
fn trunk_array(trees: &[Tree]) -> VarArray {
    let mut out = VarArray::new();
    for t in trees {
        let mut d = VarDictionary::new();
        d.set("kind", KIND_NAMES[t.kind]);
        d.set("variant", t.variant);
        d.set("xform", Transform3D::new(t.basis, Vector3::new(t.x as f32, t.y, t.z as f32)));
        d.set("custom", t.custom);
        d.set("trunk", t.trunk);
        d.set("crown", t.crown);
        d.set("scale", t.scale);
        d.set("young", t.young);
        d.set("old", t.old);
        out.push(&d.to_variant());
    }
    out
}

/// grass.run 의 한 종류: [변종, 자리, 색]
fn blade_array(list: &[Blade]) -> VarArray {
    let mut out = VarArray::new();
    for b in list {
        let mut item = VarArray::new();
        item.push(&b.variant.to_variant());
        item.push(&b.xform.to_variant());
        item.push(&b.custom.to_variant());
        out.push(&item.to_variant());
    }
    out
}

fn to_dict(p: &Placed) -> VarDictionary {
    let mut grass = VarDictionary::new();
    for (name, list) in GRASS_NAMES.iter().zip(&p.grass) {
        grass.set(*name, &blade_array(list));
    }
    let mut out = VarDictionary::new();
    out.set("trunks", &trunk_array(&p.trees));
    out.set("grass", &grass);
    out
}

/// poll 한 번에 건네는 풀 포기 수(메인 스레드가 한 프레임에 쓰는 시간)
const CHUNK: usize = 2500;

#[derive(GodotClass)]
#[class(base=RefCounted, init)]
pub struct BionPlace {
    job: Option<JoinHandle<Placed>>,
    ready: Option<Placed>,
    /// 다음에 건넬 것: 0 은 나무, 그 뒤는 풀 (종류, 첫 포기)
    next: Option<(usize, usize)>,
}

#[godot_api]
impl BionPlace {
    /// 산 위 숲(summit.rs). bin > 0 이면 섬 전체의 먼 갓, 아니면 rect 안의 나무.
    /// land: heights, size, cell, biomes, biome_size, biome_cell, paths(선분 끝점 쌍), clears(x, z, 반지름)
    #[func]
    fn summit(&self, rect: Rect2, bin: f64, land: VarDictionary) -> PackedFloat32Array {
        let take = |k: &str| land.get(k);
        let (Some(heights), Some(biomes), Some(size), Some(biome_size)) = (
            take("heights").and_then(|v| v.try_to::<PackedFloat32Array>().ok()),
            take("biomes").and_then(|v| v.try_to::<PackedByteArray>().ok()),
            take("size").and_then(|v| v.try_to::<i64>().ok()),
            take("biome_size").and_then(|v| v.try_to::<i64>().ok()),
        ) else {
            return PackedFloat32Array::new();
        };
        let (size, biome_size) = (size.max(0) as usize, biome_size.max(0) as usize);
        if heights.len() != size * size || biomes.len() != biome_size * biome_size {
            return PackedFloat32Array::new();
        }
        let ends = take("paths").and_then(|v| v.try_to::<PackedVector2Array>().ok()).unwrap_or_default();
        let paths: Vec<[f32; 4]> = ends.as_slice().as_chunks::<2>().0.iter().map(|p| [p[0].x, p[0].y, p[1].x, p[1].y]).collect();
        let spots = take("clears").and_then(|v| v.try_to::<PackedVector3Array>().ok()).unwrap_or_default();
        let clears: Vec<[f32; 3]> = spots.as_slice().iter().map(|c| [c.x, c.y, c.z]).collect();
        let num = |k: &str, d: f64| take(k).and_then(|v| v.try_to::<f64>().ok()).unwrap_or(d) as f32;
        let ground = summit::Ground { heights: heights.as_slice(), size, cell: num("cell", 16.0), biomes: biomes.as_slice(), biome_size, biome_cell: num("biome_cell", 16.0), paths: &paths, clears: &clears, species: take("species").is_some_and(|v| v.try_to::<bool>().unwrap_or(false)), rowan: take("rowan").is_some_and(|v| v.try_to::<bool>().unwrap_or(false)), styrax: take("styrax").is_some_and(|v| v.try_to::<bool>().unwrap_or(false)) };
        // bin < 0 이면 붉나무 자리(t85, sumac.rs)
        let out = if bin > 0.0 {
            summit::crowns(&ground, bin as f32)
        } else if bin < -1.5 {
            // bin -2 이면 개울가 오리나무(t85)
            crate::sumac::alders(&ground, rect.position.x, rect.position.y, rect.size.x, rect.size.y)
        } else if bin < 0.0 {
            crate::sumac::spots(&ground, rect.position.x, rect.position.y, rect.size.x, rect.size.y)
        } else {
            summit::trees(&ground, rect.position.x, rect.position.y, rect.size.x, rect.size.y)
        };
        PackedFloat32Array::from(out.as_slice())
    }

    /// t80 버섯 후보(mushroom.rs). wood 는 여섯 칸씩, trees 는 (x, z, 소나무면 1)
    /// 01-02 흩뿌림 뒤처리(cluster.rs): [원본 번호, dx, dz, 크기 배수] 줄
    #[func]
    fn cluster(&self, points: PackedVector2Array, classes: PackedByteArray) -> PackedFloat32Array {
        let flat: Vec<f32> = points.as_slice().iter().flat_map(|p| [p.x, p.y]).collect();
        PackedFloat32Array::from(crate::cluster::apply(&flat, classes.as_slice()).as_slice())
    }

    /// t119 2 m 칸의 짧은 풀 포기 (lawn.rs)
    #[func]
    fn lawn(&self, cell: Vector2i, quad: PackedFloat32Array, rocks: PackedVector3Array, paths: PackedVector2Array) -> PackedFloat32Array {
        let Ok(quad) = <[f32; 8]>::try_from(quad.as_slice()) else { return PackedFloat32Array::new() };
        let rocks: Vec<[f32; 3]> = rocks.as_slice().iter().map(|r| [r.x, r.y, r.z]).collect();
        let paths: Vec<[f32; 2]> = paths.as_slice().iter().map(|p| [p.x, p.y]).collect();
        PackedFloat32Array::from(crate::lawn::tufts(cell.x, cell.y, &quad, &rocks, &paths).as_slice())
    }

    #[func]
    fn mushrooms(&self, cell: Vector2i, wood: PackedFloat32Array, trees: PackedVector3Array, after_rain: bool) -> PackedFloat32Array {
        let trees: Vec<[f32; 3]> = trees.as_slice().iter().map(|t| [t.x, t.y, t.z]).collect();
        let out = mushroom::clumps(cell.x, cell.y, wood.as_slice().as_chunks::<6>().0, &trees, after_rain);
        PackedFloat32Array::from(out.as_slice())
    }

    /// 부른 자리에서 짓는다. 못 지으면 빈 사전
    #[func]
    fn run(&self, seed: i64, radius: f64, rect: Rect2, infos: VarDictionary) -> VarDictionary {
        read_order(seed, radius, rect, &infos).map(|o| to_dict(&compute(&o))).unwrap_or_default()
    }

    /// 작업 스레드에서 짓기 시작. 받아들였으면 true
    #[func]
    fn start(&mut self, seed: i64, radius: f64, rect: Rect2, infos: VarDictionary) -> bool {
        let Some(order) = read_order(seed, radius, rect, &infos) else { return false };
        self.job = std::thread::Builder::new().name("bion_place".into()).spawn(move || compute(&order)).ok();
        self.job.is_some()
    }

    /// 아직이면 {}. 다 지은 뒤에는 부를 때마다 한 조각: {trunks}, {kind, items} ..., {done}. 실패하면 {failed}
    #[func]
    fn poll(&mut self) -> VarDictionary {
        let mut out = VarDictionary::new();
        if self.job.as_ref().is_some_and(|j| j.is_finished()) {
            self.ready = self.job.take().and_then(|j| j.join().ok());
            self.next = None;
        } else if self.job.is_some() {
            return out;
        }
        let Some(p) = &self.ready else {
            out.set("failed", true);
            return out;
        };
        match self.next {
            None => {
                out.set("trunks", &trunk_array(&p.trees));
                self.next = Some((0, 0));
            }
            Some((k, from)) if k < p.grass.len() => {
                let to = (from + CHUNK).min(p.grass[k].len());
                out.set("kind", GRASS_NAMES[k]);
                out.set("items", &blade_array(&p.grass[k][from..to]));
                self.next = Some(if to == p.grass[k].len() { (k + 1, 0) } else { (k, to) });
            }
            Some(_) => {
                out.set("done", true);
            }
        }
        out
    }
}

impl Drop for BionPlace {
    // 창을 닫거나 섬을 다시 만들 때 스레드가 DLL 보다 오래 살지 않게 기다린다
    fn drop(&mut self) {
        if let Some(j) = self.job.take() {
            let _ = j.join();
        }
    }
}
