//! 작은 생물(t59b): 참새 떼, 잠자리, 메뚜기. 계산만 하고 노드는 만지지 않는다(plans/korea/RUST.md).
//! 같은 씨앗, 같은 입력이면 같은 결과다. 저장하지 않는다.

use godot::prelude::*;
use std::f32::consts::{PI, TAU};
use std::time::Instant;

#[derive(Clone, Copy, PartialEq, Debug, Default)]
pub struct P3 {
    pub x: f32,
    pub y: f32,
    pub z: f32,
}

fn p3(x: f32, y: f32, z: f32) -> P3 {
    P3 { x, y, z }
}

fn flat(a: P3, b: P3) -> f32 {
    ((a.x - b.x).powi(2) + (a.z - b.z).powi(2)).sqrt()
}

/// 씨앗에서만 나오는 난수(xorshift)
#[derive(Clone)]
struct Rng(u64);

impl Rng {
    fn new(seed: u64) -> Rng {
        Rng(seed.wrapping_mul(0x9E37_79B9_7F4A_7C15) | 1)
    }
    fn f(&mut self) -> f32 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        (self.0 >> 40) as f32 / 16_777_216.0
    }
    fn range(&mut self, a: f32, b: f32) -> f32 {
        a + (b - a) * self.f()
    }
}

/// 그려지는 땅의 꼭짓점 창. 대각선도 땅 메시와 같다(world_builder._surface_at)
#[derive(Default)]
pub struct Ground {
    h: Vec<f32>,
    biome: Vec<u8>,
    n: usize,
    step: f32,
    x0: f32,
    z0: f32,
}

impl Ground {
    pub fn new(h: Vec<f32>, biome: Vec<u8>, n: usize, step: f32, x0: f32, z0: f32) -> Ground {
        if n < 2 || step <= 0.0 || h.len() != n * n || biome.len() != n * n {
            return Ground::default();
        }
        Ground { h, biome, n, step, x0, z0 }
    }

    fn cell(&self, x: f32, z: f32) -> Option<(usize, usize, f32, f32)> {
        if self.n < 2 {
            return None;
        }
        let gx = (x - self.x0) / self.step;
        let gz = (z - self.z0) / self.step;
        let last = (self.n - 1) as f32;
        if !(0.0..last).contains(&gx) || !(0.0..last).contains(&gz) {
            return None;
        }
        Some((gx as usize, gz as usize, gx.fract(), gz.fract()))
    }

    pub fn height(&self, x: f32, z: f32) -> Option<f32> {
        let (ix, iz, fx, fz) = self.cell(x, z)?;
        let at = iz * self.n + ix;
        let (b, c) = (self.h[at + 1], self.h[at + self.n]);
        Some(if fx + fz <= 1.0 {
            let a = self.h[at];
            a + (b - a) * fx + (c - a) * fz
        } else {
            let d = self.h[at + self.n + 1];
            d + (c - d) * (1.0 - fx) + (b - d) * (1.0 - fz)
        })
    }

    fn biome(&self, x: f32, z: f32) -> Option<u8> {
        let (ix, iz, fx, fz) = self.cell(x, z)?;
        Some(self.biome[(iz + (fz > 0.5) as usize) * self.n + ix + (fx > 0.5) as usize])
    }
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Rule {
    Flock,
    Hover,
    Hopper,
    /// 물에 떠서 헤엄치고 자맥질(흰뺨검둥오리)
    Swim,
    /// 얕은 물 바닥을 딛고 걷는다(쇠백로)
    Wade,
    /// 한자리에 앉아 가끔 고개를 돌린다(무당거미, 사마귀, 귀뚜라미, 청개구리)
    Perch,
    /// 꽃에서 꽃으로(꿀벌)
    Visit,
    /// 풀줄기를 올라 끝에서 난다(무당벌레)
    Climb,
    /// 밑동에서 한 줄로 오간다(개미)
    Trail,
    /// 비 온 뒤에만 나와 아주 천천히 긴다(달팽이)
    Crawl,
    /// 잔잔한 민물 위를 지친다(소금쟁이)
    Skate,
}

/// 떼로 사는 새의 걸음새
#[derive(Clone, Copy, PartialEq, Debug, Default)]
pub enum Gait {
    #[default]
    Hop,
    Walk,
    /// 걷다가 껑충(까치)
    Stride,
    /// 가지에서 가지로(박새)
    Branch,
}

#[derive(Clone)]
pub struct Kind {
    pub id: String,
    pub rule: Rule,
    pub count: usize,
    pub radius: f32,
    pub flee: f32,
    pub sneak: f32,
    pub hours: (i64, i64),
    pub habitat: Vec<u8>,
    pub gait: Gait,
}

/// 동작 번호: 셰이더와 시험이 같이 쓴다
pub const REST: u8 = 0;
pub const HOP: u8 = 1;
pub const PECK: u8 = 2;
pub const FLY: u8 = 3;
pub const HOVER: u8 = 4;
pub const WALK: u8 = 5;
pub const DABBLE: u8 = 6;
pub const STIR: u8 = 7;

/// 민물 자리: 물낯의 점과 깊이
#[derive(Clone, Copy)]
pub struct Spot {
    pub at: P3,
    pub depth: f32,
}

/// 오리 몸이 물에 잠기는 깊이(발끝에서 물낯까지)
const DUCK_SINK: f32 = 0.115;
/// 비가 그친 뒤 달팽이가 남아 있는 시간(초)
const WET_SECONDS: f32 = 600.0;
/// 개미 줄의 길이(m)
const TRAIL_M: f32 = 2.6;

#[derive(Clone)]
pub struct Animal {
    pub pos: P3,
    pub yaw: f32,
    pub mode: u8,
    pub progress: f32,
    pub live: bool,
    from: P3,
    to: P3,
    t: f32,
    len: f32,
    arc: f32,
    wait: f32,
    home: P3,
    seat: usize,
    seed: f32,
    rng: Rng,
}

pub struct Swarm {
    pub kind: Kind,
    pub animals: Vec<Animal>,
    pub seats: Vec<P3>,
    center: P3,
    roam: f32,
    /// 떼 전체가 함께 쓰는 난수
    rng: Rng,
}

pub struct World {
    pub ground: Ground,
    pub swarms: Vec<Swarm>,
    pub water: Vec<Spot>,
    /// 젖은 채로 남은 시간(초)
    pub wet: f32,
    pub sounds: Vec<(String, &'static str, P3)>,
    view: (f32, f32),
    seed: u64,
}

struct Ctx {
    player: P3,
    speed: f32,
    sneaking: bool,
    hour: i64,
    calm: bool,
    view: (f32, f32),
}

impl Ctx {
    /// 이 자리에서 나타나거나 사라져도 눈에 안 띄는가: 등 뒤이거나 아주 멀다
    fn unseen(&self, at: P3, far: f32) -> bool {
        let d = flat(at, self.player);
        if d > far {
            return true;
        }
        let dot = (at.x - self.player.x) * self.view.0 + (at.z - self.player.z) * self.view.1;
        d > 12.0 && dot < 0.0
    }

    fn startle(&self, kind: &Kind) -> f32 {
        if self.sneaking || self.speed < 0.2 {
            kind.sneak
        } else if self.speed > 2.4 {
            kind.flee
        } else {
            (kind.flee + kind.sneak) * 0.45
        }
    }
}

/// 눈에 안 띄는 이만큼 먼 곳(이 거리 밖이면 앞이어도 점보다 작다)
fn far_of(rule: Rule) -> f32 {
    match rule {
        Rule::Perch | Rule::Visit | Rule::Climb | Rule::Trail | Rule::Crawl | Rule::Skate => 18.0,
        Rule::Swim | Rule::Wade => 110.0,
        Rule::Flock => 70.0,
        Rule::Hover => 40.0,
        Rule::Hopper => 30.0,
    }
}

impl World {
    pub fn new(seed: u64) -> World {
        World { ground: Ground::default(), swarms: Vec::new(), water: Vec::new(), wet: 0.0, sounds: Vec::new(), view: (0.0, -1.0), seed }
    }

    pub fn set_kinds(&mut self, kinds: Vec<Kind>) {
        let seed = self.seed;
        self.swarms = kinds
            .into_iter()
            .enumerate()
            .map(|(k, kind)| {
                let animals = (0..kind.count)
                    .map(|i| {
                        let mut rng = Rng::new(seed ^ ((k as u64 + 1) << 32) ^ (i as u64 + 1));
                        let s = rng.f();
                        let zero = P3::default();
                        Animal { pos: zero, yaw: rng.range(-PI, PI), mode: REST, progress: 0.0, live: false, from: zero, to: zero, t: 0.0, len: 0.0, arc: 0.0, wait: rng.range(0.2, 2.0), home: zero, seat: usize::MAX, seed: s, rng }
                    })
                    .collect();
                Swarm { kind, animals, seats: Vec::new(), center: P3::default(), roam: 0.0, rng: Rng::new(seed ^ ((k as u64 + 101) << 40)) }
            })
            .collect();
    }

    /// 큰 나무: 꼭대기는 까치·멧비둘기, 갓 속 가지는 박새. 지붕에도 까치가 앉는다
    pub fn share_trees(&mut self, player: P3, roofs: &[P3], mut tops: Vec<P3>, mut limbs: Vec<P3>) {
        const SEATS: usize = 40;
        let d = |p: &P3| (p.x - player.x).powi(2) + (p.z - player.z).powi(2);
        tops.sort_by(|a, b| d(a).total_cmp(&d(b)));
        limbs.sort_by(|a, b| d(a).total_cmp(&d(b)));
        for s in self.swarms.iter_mut() {
            s.seats = match s.kind.id.as_str() {
                "magpie" => roofs.iter().filter(|p| d(p) < 3600.0).take(12).chain(tops.iter()).take(SEATS).copied().collect(),
                "turtledove" => tops.iter().take(SEATS).copied().collect(),
                "tit" => limbs.iter().take(SEATS * 2).copied().collect(),
                _ => continue,
            };
        }
    }

    /// 지붕(60 m 안)과 덤불 꼭대기는 참새, 풀·덤불 끝은 1.5 m 넘게 떨어진 것을 두 잠자리가 번갈아. 가까운 것부터 40곳까지
    pub fn share_seats(&mut self, player: P3, roofs: &[P3], mut bushes: Vec<P3>, mut tips: Vec<P3>) {
        const SEATS: usize = 40;
        let d = |p: &P3| (p.x - player.x).powi(2) + (p.z - player.z).powi(2);
        bushes.sort_by(|a, b| d(a).total_cmp(&d(b)));
        tips.sort_by(|a, b| d(a).total_cmp(&d(b)));
        let perch: Vec<P3> = roofs.iter().filter(|p| d(p) < 3600.0).chain(bushes.iter()).take(SEATS).copied().collect();
        let mut picked: Vec<P3> = Vec::with_capacity(SEATS);
        for t in &tips {
            if picked.len() == SEATS {
                break;
            }
            if picked.iter().all(|p| (p.x - t.x).powi(2) + (p.y - t.y).powi(2) + (p.z - t.z).powi(2) > 2.25) {
                picked.push(*t);
            }
        }
        for s in self.swarms.iter_mut() {
            s.seats = match s.kind.id.as_str() {
                "sparrow" => perch.clone(),
                "reddragonfly" => picked.iter().step_by(2).copied().collect(),
                "skimmer" => picked.iter().skip(1).step_by(2).copied().collect(),
                _ => continue,
            };
        }
    }

    /// 벌레의 자리는 종마다 따로 준다: 가까운 것부터 60곳
    pub fn set_seats(&mut self, player: P3, id: &str, mut points: Vec<P3>) {
        let d = |p: &P3| (p.x - player.x).powi(2) + (p.z - player.z).powi(2);
        points.sort_by(|a, b| d(a).total_cmp(&d(b)));
        points.truncate(60);
        if let Some(s) = self.swarms.iter_mut().find(|s| s.kind.id == id) {
            s.seats = points;
        }
    }

    pub fn set_view(&mut self, x: f32, z: f32) {
        let len = (x * x + z * z).sqrt();
        if len > 1e-4 {
            self.view = (x / len, z / len);
        }
    }

    #[allow(clippy::too_many_arguments)]
    pub fn step(&mut self, dt: f32, player: P3, speed: f32, sneaking: bool, minute: i64, rain: f32, wind: f32) {
        self.sounds.clear();
        if dt <= 0.0 {
            return;
        }
        let ctx = Ctx { player, speed, sneaking, hour: (minute.rem_euclid(1440)) / 60, calm: rain < 0.1 && wind < 7.0, view: self.view };
        let ground = &self.ground;
        let water = &self.water;
        self.wet = if rain >= 0.1 { WET_SECONDS } else { (self.wet - dt).max(0.0) };
        let wet = self.wet > 0.0;
        for s in &mut self.swarms {
            let (from, to) = s.kind.hours;
            let hour = if from <= to { (from..to).contains(&ctx.hour) } else { ctx.hour >= from || ctx.hour < to };
            let weather = match s.kind.rule {
                Rule::Hover | Rule::Hopper | Rule::Visit | Rule::Climb | Rule::Trail | Rule::Skate => ctx.calm,
                Rule::Crawl => wet && rain < 0.6,
                _ => true,
            };
            let on = hour && weather;
            match s.kind.rule {
                Rule::Flock if s.kind.gait == Gait::Branch => branch(s, &ctx, dt, on, &mut self.sounds),
                Rule::Flock => flock(s, ground, &ctx, dt, on, &mut self.sounds),
                Rule::Swim | Rule::Wade => waterbird(s, water, ground, &ctx, dt, on, &mut self.sounds),
                Rule::Perch | Rule::Visit | Rule::Climb | Rule::Trail | Rule::Crawl | Rule::Skate => bugs(s, water, ground, &ctx, dt, on, &mut self.sounds),
                Rule::Hover => hover(s, ground, &ctx, dt, on),
                Rule::Hopper => hoppers(s, ground, &ctx, dt, on, &mut self.sounds),
            }
        }
    }

    /// MultiMesh 버퍼: 자리 12칸(3x4, 줄 차례) + 사용자 칸 4(동작, 진행도, 세기, 씨앗)
    pub fn buffer(&self, id: &str) -> Vec<f32> {
        let Some(s) = self.swarms.iter().find(|s| s.kind.id == id) else { return Vec::new() };
        let mut out = vec![0.0f32; s.animals.len() * 16];
        for (a, row) in s.animals.iter().zip(out.chunks_mut(16)) {
            let k = if a.live { 1.0 } else { 0.0 };
            let (sn, cs) = a.yaw.sin_cos();
            let sink = if s.kind.rule == Rule::Swim && a.mode != FLY { DUCK_SINK } else { 0.0 };
            row[..12].copy_from_slice(&[cs * k, 0.0, sn * k, a.pos.x, 0.0, k, 0.0, a.pos.y - sink, -sn * k, 0.0, cs * k, a.pos.z]);
            row[12..].copy_from_slice(&[a.mode as f32, a.progress, if a.mode == FLY || a.mode == HOVER { 1.0 } else { 0.0 }, a.seed]);
        }
        out
    }
}

/// 둘레에서 서식지에 맞고 눈에 안 띄는 땅 자리
fn spot(ground: &Ground, kind: &Kind, ctx: &Ctx, rng: &mut Rng, first: bool) -> Option<P3> {
    for _ in 0..24 {
        let a = rng.range(0.0, TAU);
        let d = rng.range(if first { 6.0 } else { 14.0 }, kind.radius);
        let at = p3(ctx.player.x + a.cos() * d, 0.0, ctx.player.z + a.sin() * d);
        let (Some(h), Some(b)) = (ground.height(at.x, at.z), ground.biome(at.x, at.z)) else { continue };
        if h > 0.25 && kind.habitat.contains(&b) && (first || ctx.unseen(at, far_of(kind.rule))) {
            return Some(p3(at.x, h, at.z));
        }
    }
    None
}

/// 가까운 땅 위의 한 점(서식지가 아니면 제자리)
fn near(ground: &Ground, from: P3, angle: f32, dist: f32) -> P3 {
    let (x, z) = (from.x + angle.cos() * dist, from.z + angle.sin() * dist);
    match ground.height(x, z) {
        Some(h) if h > 0.2 => p3(x, h, z),
        _ => from,
    }
}

/// 몸 앞(+Z)이 가는 쪽
fn face(a: &mut Animal, to: P3) {
    let (dx, dz) = (to.x - a.pos.x, to.z - a.pos.z);
    if dx * dx + dz * dz > 1e-6 {
        a.yaw = dx.atan2(dz);
    }
}

fn launch(a: &mut Animal, to: P3, len: f32, arc: f32, mode: u8) {
    face(a, to);
    (a.from, a.to, a.t, a.len, a.arc, a.mode, a.progress) = (a.pos, to, 0.0, len.max(0.05), arc, mode, 0.0);
}

/// 날거나 뛰는 중이면 옮기고 true. 끝나면 정확히 목표에 앉는다
fn travel(a: &mut Animal, dt: f32) -> bool {
    if a.len <= 0.0 {
        return false;
    }
    a.t += dt;
    let u = (a.t / a.len).clamp(0.0, 1.0);
    a.progress = u;
    a.pos = p3(a.from.x + (a.to.x - a.from.x) * u, a.from.y + (a.to.y - a.from.y) * u + a.arc * 4.0 * u * (1.0 - u), a.from.z + (a.to.z - a.from.z) * u);
    if u >= 1.0 {
        a.pos = a.to;
        a.len = 0.0;
        a.mode = REST;
        a.progress = 0.0;
    }
    true
}

fn flock(s: &mut Swarm, ground: &Ground, ctx: &Ctx, dt: f32, on: bool, sounds: &mut Vec<(String, &'static str, P3)>) {
    let kind = s.kind.clone();
    let mut rng = s.rng.clone();
    // 처음 놓기, 또는 떼 전체가 멀고 안 보이면 다시 놓기
    let lost = s.animals.iter().all(|a| !a.live || (flat(a.pos, ctx.player) > kind.radius * 1.4 && ctx.unseen(a.pos, far_of(kind.rule))));
    if lost && on {
        let first = s.animals.iter().all(|a| !a.live);
        let mut found = None;
        if kind.gait != Gait::Hop && !s.seats.is_empty() {
            for _ in 0..12 {
                let seat = s.seats[(rng.f() * s.seats.len() as f32) as usize % s.seats.len()];
                let c = near(ground, p3(seat.x, ground.height(seat.x, seat.z).unwrap_or(0.0), seat.z), rng.range(0.0, TAU), rng.range(1.0, 5.0));
                if c.y > 0.25 && flat(c, ctx.player) < kind.radius && flat(c, ctx.player) > 8.0 && (first || ctx.unseen(c, far_of(kind.rule))) {
                    found = Some(c);
                    break;
                }
            }
        }
        if let Some(c) = found.or_else(|| spot(ground, &kind, ctx, &mut rng, first)) {
            s.center = c;
            for a in &mut s.animals {
                a.pos = near(ground, c, a.rng.range(0.0, TAU), a.rng.range(0.1, 1.6));
                (a.live, a.mode, a.len, a.seat) = (true, REST, 0.0, usize::MAX);
            }
        }
    }
    if !on {
        for a in &mut s.animals {
            if a.live && ctx.unseen(a.pos, far_of(kind.rule)) {
                a.live = false;
            }
        }
    }
    let flee = ctx.startle(&kind);
    let scared = s.animals.iter().any(|a| a.live && flat(a.pos, ctx.player) < flee && (a.pos.y - ctx.player.y).abs() < 6.0);
    let flying = s.animals.iter().any(|a| a.live && a.mode == FLY);
    if scared && !flying {
        // 하나가 놀라면 떼가 한꺼번에: 사람에게서 먼 가지, 담, 지붕. 없으면 먼 땅
        let away = (s.center.z - ctx.player.z).atan2(s.center.x - ctx.player.x);
        let mut seats: Vec<(f32, usize)> = s.seats.iter().enumerate().filter(|(_, p)| flat(**p, ctx.player) > kind.flee + 2.0 && flat(**p, s.center) < 45.0).map(|(i, p)| (flat(*p, s.center), i)).collect();
        seats.sort_by(|a, b| a.0.total_cmp(&b.0).then(a.1.cmp(&b.1)));
        let land = near(ground, s.center, away + rng.range(-0.5, 0.5), kind.flee + rng.range(4.0, 10.0));
        let mut used = 0;
        for a in s.animals.iter_mut().filter(|a| a.live) {
            let to = if used < seats.len() {
                a.seat = seats[used].1;
                used += 1;
                s.seats[a.seat]
            } else {
                a.seat = usize::MAX;
                near(ground, land, a.rng.range(0.0, TAU), a.rng.range(0.1, 1.5))
            };
            let d = flat(a.pos, to);
            a.wait = a.rng.range(0.0, 0.25);
            launch(a, to, d / 8.0 + 0.35, 0.6 + d * 0.08, FLY);
        }
        s.center = land;
        s.roam = rng.range(10.0, 25.0);
        sounds.push((kind.id.clone(), "flush", s.center));
    }
    s.roam -= dt;
    let perched = s.animals.iter().any(|a| a.live && a.seat != usize::MAX);
    // 조용해지면 땅으로 돌아온다. 가끔 떼의 가운데가 옮겨 간다
    if s.roam <= 0.0 && !flying {
        s.roam = rng.range(8.0, 20.0);
        let next = near(ground, s.center, rng.range(0.0, TAU), rng.range(1.0, 4.0));
        if flat(next, ctx.player) > kind.flee * 0.7 {
            s.center = next;
            if perched {
                for a in s.animals.iter_mut().filter(|a| a.live && a.seat != usize::MAX) {
                    let to = near(ground, next, a.rng.range(0.0, TAU), a.rng.range(0.1, 1.5));
                    let d = flat(a.pos, to);
                    a.seat = usize::MAX;
                    a.wait = a.rng.range(0.0, 1.5);
                    launch(a, to, d / 7.0 + 0.4, 0.4, FLY);
                }
            }
        }
    }
    let center = s.center;
    for a in s.animals.iter_mut().filter(|a| a.live) {
        if a.len > 0.0 {
            if a.mode == FLY && a.wait > 0.0 {
                a.wait -= dt;
                continue;
            }
            travel(a, dt);
            continue;
        }
        a.wait -= dt;
        if a.mode == PECK {
            a.progress = (a.progress + dt / 0.7).min(1.0);
        }
        if a.wait > 0.0 {
            continue;
        }
        (a.mode, a.progress) = (REST, 0.0);
        a.wait = a.rng.range(0.25, 1.2);
        let r = a.rng.f();
        if a.seat != usize::MAX {
            a.yaw += a.rng.range(-0.8, 0.8);
        } else if r < 0.35 {
            a.mode = PECK;
        } else if r < 0.85 {
            let leash = if kind.gait == Gait::Hop { 2.2 } else { 4.0 };
            let angle = if flat(a.pos, center) > leash { (center.z - a.pos.z).atan2(center.x - a.pos.x) } else { a.rng.range(0.0, TAU) };
            let (far, time, arc, mode) = match kind.gait {
                Gait::Walk => (a.rng.range(0.12, 0.3), 0.7, 0.0, WALK),
                Gait::Stride if a.rng.f() < 0.3 => (a.rng.range(0.15, 0.35), 0.25, 0.07, HOP),
                Gait::Stride => (a.rng.range(0.2, 0.45), 0.8, 0.0, WALK),
                _ => (a.rng.range(0.08, 0.22), 0.18, 0.035, HOP),
            };
            let to = near(ground, a.pos, angle, far);
            launch(a, to, time, arc, mode);
        }
        if a.rng.f() < 0.02 {
            sounds.push((kind.id.clone(), "chirp", a.pos));
        }
    }
    s.rng = rng;
}

/// 박새: 갓 속 가지에 앉아 두리번거리고, 작은 무리가 함께 옆 나무로 옮겨 간다
fn branch(s: &mut Swarm, ctx: &Ctx, dt: f32, on: bool, sounds: &mut Vec<(String, &'static str, P3)>) {
    let kind = s.kind.clone();
    let far = far_of(kind.rule);
    let flee = ctx.startle(&kind);
    let lost = s.animals.iter().all(|a| !a.live || (flat(a.pos, ctx.player) > kind.radius * 1.4 && ctx.unseen(a.pos, far)));
    let seats = s.seats.clone();
    let Some(first_animal) = s.animals.first_mut() else { return };
    let first = !first_animal.live;
    let pick: Vec<P3> = if lost && on {
        seats.iter().copied().filter(|p| flat(*p, ctx.player) < kind.radius && flat(*p, ctx.player) > 7.0 && (first || ctx.unseen(*p, far))).collect()
    } else {
        Vec::new()
    };
    if !pick.is_empty() {
        s.center = pick[(first_animal.rng.f() * pick.len() as f32) as usize % pick.len()];
        let around: Vec<P3> = pick.iter().copied().filter(|p| flat(*p, s.center) < 5.0).collect();
        for (i, a) in s.animals.iter_mut().enumerate() {
            let at = around[i % around.len()];
            (a.live, a.pos, a.mode, a.len) = (true, p3(at.x + a.rng.range(-0.15, 0.15), at.y, at.z + a.rng.range(-0.15, 0.15)), REST, 0.0);
        }
    }
    s.roam -= dt;
    let scared = s.animals.iter().any(|a| a.live && flat(a.pos, ctx.player) < flee && (a.pos.y - ctx.player.y).abs() < 6.0);
    let flying = s.animals.iter().any(|a| a.live && a.len > 0.0 && flat(a.from, a.to) > 6.0);
    if (scared && !flying) || (s.roam <= 0.0 && on) {
        s.roam = s.animals[0].rng.range(6.0, 14.0);
        let next: Vec<P3> = seats.iter().copied().filter(|p| (3.0..25.0).contains(&flat(*p, s.center)) && flat(*p, ctx.player) > if scared { flee + 3.0 } else { flee }).collect();
        if !next.is_empty() {
            s.center = next[(s.animals[0].rng.f() * next.len() as f32) as usize % next.len()];
            let around: Vec<P3> = seats.iter().copied().filter(|p| flat(*p, s.center) < 4.0).collect();
            for (i, a) in s.animals.iter_mut().enumerate().filter(|(_, a)| a.live) {
                let at = around[i % around.len()];
                let to = p3(at.x + a.rng.range(-0.15, 0.15), at.y, at.z + a.rng.range(-0.15, 0.15));
                let d = flat(a.pos, to);
                let time = d / 6.0 + a.rng.range(0.25, 0.7);
                launch(a, to, time, 0.35, FLY);
            }
            if scared {
                sounds.push((kind.id.clone(), "flush", s.center));
            }
        }
    }
    let center = s.center;
    for a in s.animals.iter_mut().filter(|a| a.live) {
        if !on && ctx.unseen(a.pos, far) {
            a.live = false;
            continue;
        }
        if travel(a, dt) {
            continue;
        }
        a.wait -= dt;
        if a.wait > 0.0 {
            continue;
        }
        a.wait = a.rng.range(0.4, 2.0);
        a.yaw += a.rng.range(-1.4, 1.4);
        if a.rng.f() < 0.35 {
            let near_seats: Vec<P3> = seats.iter().copied().filter(|p| flat(*p, center) < 4.0 && flat(*p, a.pos) > 0.2).collect();
            if !near_seats.is_empty() {
                let to = near_seats[(a.rng.f() * near_seats.len() as f32) as usize % near_seats.len()];
                let d = flat(a.pos, to);
                launch(a, to, d / 5.0 + 0.2, 0.2, FLY);
            }
        }
        if a.rng.f() < 0.06 {
            sounds.push((kind.id.clone(), "chirp", a.pos));
        }
    }
}

/// 오리와 쇠백로: 민물 자리 사이를 천천히 다니고, 놀라면 먼 물로 날아간다
fn waterbird(s: &mut Swarm, water: &[Spot], ground: &Ground, ctx: &Ctx, dt: f32, on: bool, sounds: &mut Vec<(String, &'static str, P3)>) {
    let kind = s.kind.clone();
    let wade = kind.rule == Rule::Wade;
    let fits = |w: &&Spot| if wade { (0.02..=0.22).contains(&w.depth) } else { w.depth >= 0.2 };
    let stand = |w: &Spot| if wade { p3(w.at.x, w.at.y - w.depth, w.at.z) } else { w.at };
    let far = far_of(kind.rule);
    let flee = ctx.startle(&kind);
    let lost = s.animals.iter().all(|a| !a.live || (flat(a.pos, ctx.player) > kind.radius * 1.4 && ctx.unseen(a.pos, far)));
    let Some(lead) = s.animals.first_mut() else { return };
    let first = !lead.live;
    if lost && on {
        let pick: Vec<&Spot> = water.iter().filter(fits).filter(|w| flat(w.at, ctx.player) < kind.radius && flat(w.at, ctx.player) > flee + 4.0 && (first || ctx.unseen(w.at, far))).collect();
        if !pick.is_empty() {
            s.center = pick[(lead.rng.f() * pick.len() as f32) as usize % pick.len()].at;
            let around: Vec<&Spot> = pick.iter().copied().filter(|w| flat(w.at, s.center) < 5.0).collect();
            for a in &mut s.animals {
                let w = around[(a.rng.f() * around.len() as f32) as usize % around.len()];
                (a.live, a.pos, a.mode, a.len) = (true, stand(w), REST, 0.0);
            }
        }
    }
    let scared = s.animals.iter().any(|a| a.live && flat(a.pos, ctx.player) < flee && (a.pos.y - ctx.player.y).abs() < 6.0);
    let flying = s.animals.iter().any(|a| a.live && a.mode == FLY);
    if scared && !flying {
        let away: Vec<&Spot> = water.iter().filter(fits).filter(|w| flat(w.at, ctx.player) > flee + 10.0 && (8.0..90.0).contains(&flat(w.at, s.center))).collect();
        let first_animal = &mut s.animals[0];
        let land = if away.is_empty() {
            let angle = (s.center.z - ctx.player.z).atan2(s.center.x - ctx.player.x);
            near(ground, s.center, angle, flee + first_animal.rng.range(10.0, 20.0))
        } else {
            stand(away[(first_animal.rng.f() * away.len() as f32) as usize % away.len()])
        };
        for a in s.animals.iter_mut().filter(|a| a.live) {
            let to = p3(land.x + a.rng.range(-0.8, 0.8), land.y, land.z + a.rng.range(-0.8, 0.8));
            let d = flat(a.pos, to);
            launch(a, to, d / 7.0 + 0.6, 2.0 + d * 0.12, FLY);
        }
        s.center = land;
        sounds.push((kind.id.clone(), "flush", land));
    }
    for a in s.animals.iter_mut().filter(|a| a.live) {
        if !on && ctx.unseen(a.pos, far) {
            a.live = false;
            continue;
        }
        if a.len > 0.0 {
            travel(a, dt);
            continue;
        }
        a.wait -= dt;
        if a.mode == DABBLE || a.mode == STIR {
            a.progress = (a.progress + dt / 2.2).min(1.0);
        }
        if a.wait > 0.0 {
            continue;
        }
        (a.mode, a.progress) = (REST, 0.0);
        a.wait = a.rng.range(0.8, 3.5);
        let r = a.rng.f();
        if r < 0.22 {
            a.mode = if wade { STIR } else { DABBLE };
            a.wait = 2.2;
        } else if r < 0.8 {
            let next: Vec<&Spot> = water.iter().filter(fits).filter(|w| (0.4..3.5).contains(&flat(w.at, a.pos))).collect();
            if !next.is_empty() {
                let to = stand(next[(a.rng.f() * next.len() as f32) as usize % next.len()]);
                let d = flat(a.pos, to);
                launch(a, to, d / if wade { 0.22 } else { 0.35 }, 0.0, WALK);
            }
        }
        if a.rng.f() < 0.02 {
            sounds.push((kind.id.clone(), "chirp", a.pos));
        }
    }
}

/// 작은 벌레와 청개구리. animals 의 home 은 지금 붙은 자리(꽃, 줄기 끝, 밑동, 돌 틈, 잎)
fn bugs(s: &mut Swarm, water: &[Spot], ground: &Ground, ctx: &Ctx, dt: f32, on: bool, sounds: &mut Vec<(String, &'static str, P3)>) {
    let kind = s.kind.clone();
    let far = far_of(kind.rule).min(kind.radius * 0.6); // 작아서 몇 m 밖에서 생겨도 안 보인다. 반경보다 크면 다시 못 나온다
    let flee = ctx.startle(&kind);
    let seats: Vec<P3> = if kind.rule == Rule::Skate { water.iter().filter(|w| w.depth > 0.04).map(|w| w.at).collect() } else { s.seats.clone() };
    let mut taken: Vec<P3> = s.animals.iter().filter(|a| a.live).map(|a| a.home).collect();
    for i in 0..s.animals.len() {
        let a = &mut s.animals[i];
        if a.live && (flat(a.pos, ctx.player) > kind.radius * 1.5 || !on) && ctx.unseen(a.pos, far) {
            a.live = false;
        }
        if !a.live {
            if !on || seats.is_empty() {
                continue;
            }
            let first = a.to == P3::default();
            let shared = kind.rule == Rule::Trail;
            let free: Vec<P3> = seats.iter().copied().filter(|p| flat(*p, ctx.player) < kind.radius && (first || ctx.unseen(*p, far)) && (shared || !taken.iter().any(|t| flat(*t, *p) < 0.3))).collect();
            if free.is_empty() {
                continue;
            }
            // 개미는 가장 가까운 밑동 하나에 줄을 선다. 나머지는 흩어져 앉는다
            let home = if shared { free.iter().copied().min_by(|x, y| flat(*x, ctx.player).total_cmp(&flat(*y, ctx.player))).unwrap_or(free[0]) } else { free[(a.rng.f() * free.len() as f32) as usize % free.len()] };
            taken.push(home);
            (a.live, a.home, a.pos, a.to, a.mode, a.len) = (true, home, home, home, REST, 0.0);
            a.t = i as f32 / kind.count.max(1) as f32;
            if kind.rule == Rule::Climb {
                a.pos.y = home.y - a.rng.range(0.15, 0.3);
            }
        }
        if kind.rule == Rule::Trail {
            // 밑동에서 길섶 쪽으로 구불구불 갔다가 돌아온다. t 는 한 바퀴의 자리
            let home = a.home;
            a.t = (a.t + dt * 0.02 / (2.0 * TRAIL_M)).fract();
            let u = if a.t < 0.5 { a.t * 2.0 } else { 2.0 - a.t * 2.0 };
            let heading = (home.x * 12.9 + home.z * 7.3).rem_euclid(TAU);
            let bend = (u * 9.0).sin() * 0.09 + if a.t < 0.5 { 0.012 } else { -0.012 };
            let x = home.x + heading.cos() * u * TRAIL_M - heading.sin() * bend;
            let z = home.z + heading.sin() * u * TRAIL_M + heading.cos() * bend;
            let to = p3(x, ground.height(x, z).unwrap_or(home.y), z);
            face(a, to);
            (a.pos, a.mode, a.progress) = (to, WALK, (a.progress + dt * 2.0).fract());
            continue;
        }
        if travel(a, dt) {
            if a.len <= 0.0 {
                // 무당벌레는 줄기 아래에 앉았다: 끝은 wait 에 남긴 높이만큼 위
                a.home = if kind.rule == Rule::Climb { p3(a.pos.x, a.pos.y + a.wait.max(0.0), a.pos.z) } else { a.pos };
                a.wait = 0.5;
            }
            continue;
        }
        let near_player = flat(a.pos, ctx.player) < flee && (a.pos.y - ctx.player.y).abs() < 2.5;
        a.wait -= dt;
        match kind.rule {
            Rule::Perch => {
                if near_player {
                    // 놀라면 가까운 다른 자리로 뛴다
                    if let Some(to) = seats.iter().copied().filter(|p| flat(*p, ctx.player) > flee + 0.5 && flat(*p, a.pos) < 3.0).min_by(|x, y| flat(*x, a.pos).total_cmp(&flat(*y, a.pos))) {
                        launch(a, to, 0.35, 0.25, FLY);
                        continue;
                    }
                }
                if a.wait <= 0.0 {
                    a.wait = a.rng.range(2.0, 8.0);
                    if kind.id == "mantis" {
                        a.yaw += a.rng.range(-0.5, 0.5);
                    }
                    // 귀뚜라미는 저녁과 밤, 청개구리는 비 올 때와 밤에 운다
                    let night = !(6..18).contains(&ctx.hour);
                    let sings = (kind.id == "cricket") || (kind.id == "treefrog" && (night || !ctx.calm));
                    if sings && a.rng.f() < 0.5 {
                        sounds.push((kind.id.clone(), "chirp", a.pos));
                    }
                }
            }
            Rule::Visit => {
                if a.wait <= 0.0 || near_player {
                    a.wait = a.rng.range(2.0, 5.0);
                    let next: Vec<P3> = seats.iter().copied().filter(|p| (0.15..4.0).contains(&flat(*p, a.pos)) && (!near_player || flat(*p, ctx.player) > flee)).collect();
                    let to = if next.is_empty() { p3(a.home.x + a.rng.range(-0.3, 0.3), a.home.y, a.home.z + a.rng.range(-0.3, 0.3)) } else { next[(a.rng.f() * next.len() as f32) as usize % next.len()] };
                    let d = flat(a.pos, to);
                    launch(a, to, d / 0.9 + 0.4, 0.12, FLY);
                }
            }
            Rule::Climb => {
                if a.pos.y < a.home.y - 0.004 {
                    a.pos.y = (a.pos.y + dt * 0.012).min(a.home.y);
                    a.mode = WALK;
                    a.progress = (a.progress + dt).fract();
                    a.wait = a.rng.range(1.0, 3.0);
                } else if a.wait <= 0.0 || near_player {
                    // 끝에 닿으면 날개를 펴고 다른 줄기로
                    let next: Vec<P3> = seats.iter().copied().filter(|p| (0.5..5.0).contains(&flat(*p, a.pos))).collect();
                    if !next.is_empty() {
                        let tip = next[(a.rng.f() * next.len() as f32) as usize % next.len()];
                        let low = p3(tip.x, tip.y - a.rng.range(0.15, 0.3), tip.z);
                        let d = flat(a.pos, low);
                        launch(a, low, d / 1.5 + 0.5, 0.35, FLY);
                        a.wait = tip.y - low.y; // 닿은 뒤 오를 높이
                    }
                    a.mode = if a.len > 0.0 { FLY } else { REST };
                } else {
                    a.mode = REST;
                }
            }
            Rule::Crawl => {
                if a.wait <= 0.0 {
                    a.wait = a.rng.range(4.0, 12.0);
                    let angle = a.rng.range(0.0, TAU);
                    let to = near(ground, a.pos, angle, a.rng.range(0.02, 0.08));
                    if to != a.pos && (to.y - a.pos.y).abs() < 0.05 {
                        launch(a, to, flat(a.pos, to) / 0.006 + 0.1, 0.0, WALK);
                    }
                }
            }
            Rule::Skate if a.wait <= 0.0 || near_player => {
                a.wait = a.rng.range(0.3, 1.8);
                let angle = if near_player { (a.pos.z - ctx.player.z).atan2(a.pos.x - ctx.player.x) } else { a.rng.range(0.0, TAU) };
                let d = a.rng.range(0.1, 0.5);
                let to = p3(a.pos.x + angle.cos() * d, a.pos.y, a.pos.z + angle.sin() * d);
                if water.iter().any(|w| w.depth > 0.02 && flat(w.at, to) < 1.8 && (w.at.y - to.y).abs() < 0.05) {
                    launch(a, to, 0.22, 0.0, WALK);
                }
            }
            _ => {}
        }
    }
}

fn hover(s: &mut Swarm, ground: &Ground, ctx: &Ctx, dt: f32, on: bool) {
    let kind = s.kind.clone();
    let flee = ctx.startle(&kind);
    for i in 0..s.animals.len() {
        let taken: Vec<P3> = s.animals.iter().filter(|o| o.live).map(|o| o.home).collect();
        let a = &mut s.animals[i];
        let gone = a.live && (flat(a.pos, ctx.player) > kind.radius * 1.5 || !on) && ctx.unseen(a.pos, far_of(kind.rule));
        if gone {
            a.live = false;
        }
        if !a.live {
            if !on {
                continue;
            }
            // 늘 돌아올 자리 하나: 앉을 자리(가지 끝, 난간, 벼 이삭)에서, 없으면 풀 끝 높이
            let free: Vec<P3> = s.seats.iter().copied().filter(|p| flat(*p, ctx.player) < kind.radius && ctx.unseen(*p, far_of(kind.rule)) && !taken.contains(p)).collect();
            let home = if free.is_empty() {
                spot(ground, &kind, ctx, &mut a.rng, false).or_else(|| spot(ground, &kind, ctx, &mut a.rng, true)).map(|p| p3(p.x, p.y + a.rng.range(0.35, 0.7), p.z))
            } else {
                Some(free[(a.rng.f() * free.len() as f32) as usize % free.len()])
            };
            let Some(home) = home else { continue };
            (a.live, a.home, a.pos, a.mode, a.len) = (true, home, home, REST, 0.0);
        }
        if travel(a, dt) {
            if a.len <= 0.0 && flat(a.pos, a.home) > 0.01 {
                a.mode = HOVER; // 떠서 멈춘다
                a.wait = a.rng.range(0.4, 1.8);
            }
            continue;
        }
        a.wait -= dt;
        let near_player = flat(a.pos, ctx.player) < flee && (a.pos.y - ctx.player.y).abs() < 2.5;
        if a.wait > 0.0 && !near_player {
            continue;
        }
        let home_now = flat(a.pos, a.home) < 0.01;
        if home_now && !near_player && (!on || a.rng.f() < 0.55) {
            a.wait = a.rng.range(2.0, 7.0); // 앉아서 날개를 앞으로 내린다
            continue;
        }
        let to = if !near_player && !home_now && (!on || a.rng.f() < 0.4) {
            a.home
        } else {
            let angle = if near_player { (a.pos.z - ctx.player.z).atan2(a.pos.x - ctx.player.x) } else { a.rng.range(0.0, TAU) };
            let d = if near_player { a.rng.range(2.0, 3.0) } else { a.rng.range(0.4, 1.6) };
            let (x, z) = (a.home.x + angle.cos() * d, a.home.z + angle.sin() * d);
            let floor = ground.height(x, z).map_or(a.home.y - 0.5, |h| h.max(0.0));
            p3(x, (a.home.y + a.rng.range(-0.15, 0.35)).max(floor + 0.25), z)
        };
        let d = flat(a.pos, to);
        launch(a, to, d / 4.5 + 0.08, 0.0, FLY);
        a.wait = 0.0;
        if to == a.home {
            a.wait = a.rng.range(2.0, 7.0);
        }
    }
}

fn hoppers(s: &mut Swarm, ground: &Ground, ctx: &Ctx, dt: f32, on: bool, sounds: &mut Vec<(String, &'static str, P3)>) {
    let kind = s.kind.clone();
    // 뛰면 더 멀리서 더 많이 튄다
    let flee = ctx.startle(&kind);
    for a in &mut s.animals {
        let gone = a.live && (flat(a.pos, ctx.player) > kind.radius * 1.4 || !on) && ctx.unseen(a.pos, far_of(kind.rule));
        if gone {
            a.live = false;
        }
        if !a.live {
            if !on {
                continue;
            }
            let first = a.to == P3::default();
            let Some(at) = spot(ground, &kind, ctx, &mut a.rng, first) else { continue };
            (a.live, a.pos, a.to, a.mode, a.len) = (true, at, at, REST, 0.0);
        }
        if travel(a, dt) {
            continue;
        }
        if flat(a.pos, ctx.player) < flee {
            let away = (a.pos.z - ctx.player.z).atan2(a.pos.x - ctx.player.x) + a.rng.range(-0.7, 0.7);
            let d = a.rng.range(2.0, 4.0);
            let to = near(ground, a.pos, away, d);
            let arc = a.rng.range(0.4, 0.9);
            launch(a, to, 0.35 + d * 0.09, arc, FLY);
            sounds.push((kind.id.clone(), "jump", a.pos));
            continue;
        }
        a.wait -= dt;
        if a.wait <= 0.0 {
            a.wait = a.rng.range(1.5, 6.0);
            if a.rng.f() < 0.3 {
                let angle = a.rng.range(0.0, TAU);
                let to = near(ground, a.pos, angle, a.rng.range(0.05, 0.15));
                launch(a, to, 0.5, 0.0, HOP);
            }
        }
    }
}

fn number(d: &VarDictionary, key: &str, other: f64) -> f64 {
    d.get(key).and_then(|v| v.try_to::<f64>().ok().or_else(|| v.try_to::<i64>().ok().map(|i| i as f64))).unwrap_or(other)
}

#[derive(GodotClass)]
#[class(base=RefCounted)]
pub struct BionLife {
    world: World,
    bushes: Vec<P3>,
    tips: Vec<P3>,
    base: Base<RefCounted>,
}

#[godot_api]
impl IRefCounted for BionLife {
    fn init(base: Base<RefCounted>) -> Self {
        BionLife { world: World::new(2026), bushes: Vec::new(), tips: Vec::new(), base }
    }
}

#[godot_api]
impl BionLife {
    /// {seed, kinds:[{id, rule, count, radius_m, flee_m, sneak_m, from_h, to_h, habitat: PackedByteArray}]}
    #[func]
    fn configure(&mut self, d: VarDictionary) {
        self.world = World::new(number(&d, "seed", 2026.0) as u64);
        let Some(list) = d.get("kinds").and_then(|v| v.try_to::<VarArray>().ok()) else { return };
        let mut kinds = Vec::new();
        for v in list.iter_shared() {
            let Ok(k) = v.try_to::<VarDictionary>() else { continue };
            let text = |key: &str| k.get(key).and_then(|v| v.try_to::<GString>().ok()).map(|s| s.to_string()).unwrap_or_default();
            let rule = match text("rule").as_str() {
                "flock" => Rule::Flock,
                "hover" => Rule::Hover,
                "hopper" => Rule::Hopper,
                "swim" => Rule::Swim,
                "wade" => Rule::Wade,
                "perch" => Rule::Perch,
                "visit" => Rule::Visit,
                "climb" => Rule::Climb,
                "trail" => Rule::Trail,
                "crawl" => Rule::Crawl,
                "skate" => Rule::Skate,
                _ => continue,
            };
            let gait = match text("gait").as_str() {
                "walk" => Gait::Walk,
                "stride" => Gait::Stride,
                "branch" => Gait::Branch,
                _ => Gait::Hop,
            };
            kinds.push(Kind {
                id: text("id"),
                rule,
                gait,
                count: (number(&k, "count", 0.0) as usize).min(256),
                radius: number(&k, "radius_m", 30.0) as f32,
                flee: number(&k, "flee_m", 3.0) as f32,
                sneak: number(&k, "sneak_m", 1.0) as f32,
                hours: (number(&k, "from_h", 6.0) as i64, number(&k, "to_h", 18.0) as i64),
                habitat: k.get("habitat").and_then(|v| v.try_to::<PackedByteArray>().ok()).map(|a| a.to_vec()).unwrap_or_default(),
            });
        }
        self.world.set_kinds(kinds);
    }

    /// 그려지는 땅 꼭짓점 n x n (step_m 간격, origin = 첫 꼭짓점의 x, z)
    #[func]
    fn set_ground(&mut self, h: PackedFloat32Array, n: i64, step_m: f64, biome: PackedByteArray, origin: Vector2) {
        self.world.ground = Ground::new(h.to_vec(), biome.to_vec(), n.max(0) as usize, step_m as f32, origin.x, origin.y);
    }

    /// 앉을 자리를 새로 모으기 시작
    #[func]
    fn seats_begin(&mut self) {
        self.bushes.clear();
        self.tips.clear();
    }

    /// 한 프레임에 본 만큼: 덤불 꼭대기, 키 큰 풀과 덤불 끝
    #[func]
    fn seats_add(&mut self, bushes: PackedVector3Array, tips: PackedVector3Array) {
        self.bushes.extend(bushes.as_slice().iter().map(|v| p3(v.x, v.y, v.z)));
        self.tips.extend(tips.as_slice().iter().map(|v| p3(v.x, v.y, v.z)));
    }

    /// 큰 나무의 꼭대기와 갓 속 가지(다 모아서 한 번에)
    #[func]
    fn seats_trees(&mut self, player: Vector3, roofs: PackedVector3Array, tops: PackedVector3Array, limbs: PackedVector3Array) {
        let take = |a: &PackedVector3Array| a.as_slice().iter().map(|v| p3(v.x, v.y, v.z)).collect::<Vec<P3>>();
        self.world.share_trees(p3(player.x, player.y, player.z), &take(&roofs), take(&tops), take(&limbs));
    }

    /// 벌레 한 종이 붙을 자리(꽃, 줄기 끝, 밑동, 돌 틈, 잎, 가지 사이)
    #[func]
    fn set_seats(&mut self, player: Vector3, kind: GString, points: PackedVector3Array) {
        let points = points.as_slice().iter().map(|v| p3(v.x, v.y, v.z)).collect();
        self.world.set_seats(p3(player.x, player.y, player.z), &kind.to_string(), points);
    }

    /// 민물 자리를 새로 준다: 물낯의 점과 깊이
    #[func]
    fn set_water(&mut self, points: PackedVector3Array, depths: PackedFloat32Array) {
        self.world.water = points.as_slice().iter().zip(depths.as_slice()).map(|(v, d)| Spot { at: p3(v.x, v.y, v.z), depth: *d }).collect();
    }

    /// 다 모였으면 가까운 것부터 골라 나눠 준다
    #[func]
    fn seats_end(&mut self, player: Vector3, roofs: PackedVector3Array) {
        let roofs: Vec<P3> = roofs.as_slice().iter().map(|v| p3(v.x, v.y, v.z)).collect();
        let (bushes, tips) = (std::mem::take(&mut self.bushes), std::mem::take(&mut self.tips));
        self.world.share_seats(p3(player.x, player.y, player.z), &roofs, bushes, tips);
    }

    /// 카메라가 보는 쪽(x, z). 등 뒤에서만 새로 놓는다
    #[func]
    fn set_view(&mut self, forward: Vector2) {
        self.world.set_view(forward.x, forward.y);
    }

    /// 걸린 마이크로초
    #[allow(clippy::too_many_arguments)]
    #[func]
    fn step(&mut self, dt: f64, player: Vector3, player_speed: f64, sneaking: bool, minute: i64, rain: f64, wind: Vector2) -> i64 {
        let started = Instant::now();
        self.world.step((dt as f32).clamp(0.0, 0.1), p3(player.x, player.y, player.z), player_speed as f32, sneaking, minute, rain as f32, wind.length());
        started.elapsed().as_micros() as i64
    }

    #[func]
    fn buffer(&self, kind: GString) -> PackedFloat32Array {
        PackedFloat32Array::from(self.world.buffer(&kind.to_string()).as_slice())
    }

    #[func]
    fn sounds(&self) -> VarArray {
        let mut out = VarArray::new();
        for (kind, what, at) in &self.world.sounds {
            let mut d = VarDictionary::new();
            d.set("kind", kind.as_str());
            d.set("what", *what);
            d.set("at", Vector3::new(at.x, at.y, at.z));
            out.push(&d.to_variant());
        }
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn kinds() -> Vec<Kind> {
        let k = |id: &str, rule, count, flee, sneak| Kind { id: id.into(), rule, count, radius: 30.0, flee, sneak, hours: (6, 18), habitat: vec![1], gait: Gait::Hop };
        vec![k("sparrow", Rule::Flock, 10, 12.0, 5.0), k("red", Rule::Hover, 10, 2.0, 0.6), k("hopper", Rule::Hopper, 40, 2.0, 0.5)]
    }

    fn world(seed: u64) -> World {
        let mut w = World::new(seed);
        let n = 65;
        let h: Vec<f32> = (0..n * n).map(|i| 3.0 + ((i % n) as f32 * 0.37).sin() + ((i / n) as f32 * 0.23).cos()).collect();
        w.ground = Ground::new(h, vec![1; n * n], n, 4.0, -128.0, -128.0);
        w.set_kinds(kinds());
        w
    }

    fn run(w: &mut World, seconds: f32, player: P3, speed: f32, sneaking: bool) {
        for _ in 0..(seconds * 60.0) as usize {
            w.step(1.0 / 60.0, player, speed, sneaking, 720, 0.0, 1.0);
        }
    }

    #[test]
    fn same_seed_same_result() {
        let (mut a, mut b, mut c) = (world(7), world(7), world(8));
        for w in [&mut a, &mut b, &mut c] {
            run(w, 20.0, p3(0.0, 4.0, 0.0), 3.0, false);
        }
        for id in ["sparrow", "red", "hopper"] {
            assert_eq!(a.buffer(id), b.buffer(id));
            assert_ne!(a.buffer(id), c.buffer(id));
        }
    }

    #[test]
    fn resting_animals_touch_ground_and_nobody_pops_in_view() {
        let mut w = world(3);
        w.set_view(0.0, -1.0);
        let mut player = p3(-60.0, 4.0, 0.0);
        let mut before: Vec<Vec<(bool, P3)>> = Vec::new();
        for i in 0..60 * 90 {
            player.x += 1.4 / 60.0;
            w.step(1.0 / 60.0, player, 1.4, false, 720, 0.0, 1.0);
            let now: Vec<Vec<(bool, P3)>> = w.swarms.iter().map(|s| s.animals.iter().map(|a| (a.live, a.pos)).collect()).collect();
            if i > 0 {
                for (k, (s, old)) in w.swarms.iter().zip(&before).enumerate() {
                    for (a, o) in s.animals.iter().zip(old) {
                        // 새로 생기거나, 사라지거나, 순간 이동한 것은 12m 안 앞쪽에 있으면 안 된다
                        let jumped = a.live != o.0 || (a.live && flat(a.pos, o.1) > 0.5);
                        let at = if a.live { a.pos } else { o.1 };
                        assert!(!(jumped && flat(at, player) < 12.0 && at.z < player.z), "kind {k} popped at {at:?}");
                        if a.live && a.mode == REST && s.kind.rule != Rule::Hover && a.seat == usize::MAX {
                            let h = w.ground.height(a.pos.x, a.pos.z).unwrap();
                            assert!((a.pos.y - h).abs() < 0.01, "kind {k} floats {}", a.pos.y - h);
                        }
                    }
                }
            }
            before = now;
        }
    }

    #[test]
    fn running_flushes_the_flock_sneaking_does_not() {
        let mut w = world(5);
        run(&mut w, 3.0, p3(0.0, 4.0, 0.0), 0.0, false);
        let c = w.swarms[0].center;
        run(&mut w, 2.0, p3(c.x - 9.0, c.y, c.z), 1.0, true);
        assert!(w.swarms[0].animals.iter().all(|a| a.mode != FLY), "sneaking at 9 m flushed");
        w.step(1.0 / 60.0, p3(c.x - 9.0, c.y, c.z), 3.5, false, 720, 0.0, 1.0);
        let flying = w.swarms[0].animals.iter().filter(|a| a.mode == FLY).count();
        assert_eq!(flying, 10, "the whole flock leaves together");
    }

    #[test]
    fn hoppers_jump_away_and_land_on_ground() {
        let mut w = world(9);
        run(&mut w, 1.0, p3(0.0, 4.0, 0.0), 0.0, false);
        let from = w.swarms[2].animals.iter().find(|a| a.live).unwrap().pos;
        run(&mut w, 0.1, p3(from.x - 1.0, from.y, from.z), 1.4, false);
        let a = w.swarms[2].animals.iter().find(|a| a.mode == FLY).expect("jumped");
        let (to, len) = (a.to, flat(a.from, a.to));
        assert!((1.9..4.1).contains(&len), "jump {len}");
        assert!((to.y - w.ground.height(to.x, to.z).unwrap()).abs() < 0.01);
    }

    fn village(seed: u64) -> World {
        let mut w = World::new(seed);
        let n = 65;
        w.ground = Ground::new(vec![3.0; n * n], vec![1; n * n], n, 4.0, -128.0, -128.0);
        let k = |id: &str, rule, gait, count, flee| Kind { id: id.into(), rule, gait, count, radius: 45.0, flee, sneak: flee * 0.4, hours: (6, 18), habitat: vec![1] };
        w.set_kinds(vec![
            k("magpie", Rule::Flock, Gait::Stride, 3, 7.0),
            k("turtledove", Rule::Flock, Gait::Walk, 2, 8.0),
            k("tit", Rule::Flock, Gait::Branch, 6, 4.0),
            k("spotbill", Rule::Swim, Gait::Hop, 4, 12.0),
            k("egret", Rule::Wade, Gait::Hop, 2, 12.0),
        ]);
        let ring = |r: f32, y: f32| (0..24).map(|i| p3((i as f32 * 0.26).cos() * r, y, (i as f32 * 0.26).sin() * r)).collect::<Vec<_>>();
        w.share_trees(p3(0.0, 3.0, 0.0), &[], ring(20.0, 9.0), ring(18.0, 5.5));
        for i in 0..30 {
            for j in 0..12 {
                let depth = if j < 4 { 0.12 } else { 0.8 };
                w.water.push(Spot { at: p3(-15.0 + i as f32, 3.2, -22.0 - j as f32), depth });
            }
        }
        w
    }

    #[test]
    fn village_birds_stay_where_they_belong() {
        let mut w = village(4);
        run(&mut w, 40.0, p3(0.0, 3.0, 0.0), 0.0, false);
        let mut seen = std::collections::HashSet::new();
        for _ in 0..1800 {
            w.step(1.0 / 60.0, p3(0.0, 3.0, 0.0), 0.0, false, 720, 0.0, 1.0);
            for s in &w.swarms {
                for a in s.animals.iter().filter(|a| a.live) {
                    seen.insert((s.kind.id.clone(), a.mode));
                    if a.len > 0.0 {
                        continue;
                    }
                    match s.kind.rule {
                        Rule::Swim => assert!((a.pos.y - 3.2).abs() < 0.01, "duck off the water {}", a.pos.y),
                        Rule::Wade => assert!((a.pos.y - 3.08).abs() < 0.01, "egret feet {}", a.pos.y),
                        _ if s.kind.gait == Gait::Branch => assert!((a.pos.y - 5.5).abs() < 0.01, "tit off its branch {}", a.pos.y),
                        _ if a.seat == usize::MAX => assert!((a.pos.y - 3.0).abs() < 0.01, "{} floats {}", s.kind.id, a.pos.y),
                        _ => {}
                    }
                }
            }
        }
        for (id, mode) in [("magpie", WALK), ("magpie", HOP), ("turtledove", WALK), ("tit", FLY), ("spotbill", DABBLE), ("spotbill", WALK), ("egret", STIR)] {
            assert!(seen.contains(&(id.to_string(), mode)), "{id} never did {mode}");
        }
        let b = w.buffer("spotbill");
        assert!((b[7] - (3.2 - DUCK_SINK)).abs() < 0.01, "duck body sits in the water");
    }

    #[test]
    fn village_birds_fly_off_together() {
        for i in [0, 1, 3] {
            let mut w = village(6); // a fresh world per kind: one flush must not carry into the next
            run(&mut w, 3.0, p3(0.0, 3.0, 0.0), 0.0, false);
            let from = w.swarms[i].animals[0].pos;
            w.step(1.0 / 60.0, p3(from.x, 3.0, from.z + 3.0), 4.0, false, 720, 0.0, 1.0);
            assert!(w.swarms[i].animals.iter().all(|a| a.mode == FLY), "{} stayed", w.swarms[i].kind.id);
            assert!(w.sounds.iter().any(|(k, what, _)| *k == w.swarms[i].kind.id && *what == "flush"));
        }
    }

    #[test]
    fn flocks_follow_a_far_move() {
        let mut w = village(4);
        run(&mut w, 5.0, p3(0.0, 3.0, 0.0), 0.0, false);
        let n = 65;
        w.ground = Ground::new(vec![3.0; n * n], vec![1; n * n], n, 4.0, 872.0, -128.0);
        w.set_view(1.0, 0.0);
        run(&mut w, 15.0, p3(1000.0, 3.0, 0.0), 0.0, false);
        for s in w.swarms.iter().filter(|s| s.kind.id == "magpie" || s.kind.id == "turtledove") {
            for a in &s.animals {
                assert!(flat(a.pos, p3(1000.0, 3.0, 0.0)) < 80.0, "{} stayed at {:?}", s.kind.id, a.pos);
            }
        }
    }

    fn garden(seed: u64) -> World {
        let mut w = World::new(seed);
        let n = 65;
        w.ground = Ground::new(vec![3.0; n * n], vec![1; n * n], n, 4.0, -128.0, -128.0);
        let k = |id: &str, rule, count, hours| Kind { id: id.into(), rule, gait: Gait::Hop, count, radius: 14.0, flee: 1.0, sneak: 0.4, hours, habitat: vec![1] };
        w.set_kinds(vec![
            k("spider", Rule::Perch, 3, (0, 24)),
            k("bee", Rule::Visit, 5, (9, 17)),
            k("ladybird", Rule::Climb, 4, (8, 18)),
            k("ant", Rule::Trail, 12, (7, 19)),
            k("snail", Rule::Crawl, 4, (0, 24)),
            k("strider", Rule::Skate, 6, (7, 18)),
            k("cricket", Rule::Perch, 4, (17, 5)),
        ]);
        let ring: Vec<P3> = (0..16).map(|i| p3((i as f32 * 0.39).cos() * 5.0, 3.5, (i as f32 * 0.39).sin() * 5.0)).collect();
        let low: Vec<P3> = ring.iter().map(|p| p3(p.x, 3.0, p.z)).collect();
        for id in ["spider", "bee", "ladybird"] {
            w.set_seats(p3(0.0, 3.0, 0.0), id, ring.clone());
        }
        for id in ["ant", "snail", "cricket"] {
            w.set_seats(p3(0.0, 3.0, 0.0), id, low.clone());
        }
        for i in 0..8 {
            for j in 0..8 {
                w.water.push(Spot { at: p3(-9.0 + i as f32, 3.4, -9.0 + j as f32), depth: 0.3 });
            }
        }
        w
    }

    fn live(w: &World, id: &str) -> usize {
        w.swarms.iter().find(|s| s.kind.id == id).unwrap().animals.iter().filter(|a| a.live).count()
    }

    #[test]
    fn small_creatures_come_out_at_their_hour() {
        let mut w = garden(2);
        run(&mut w, 40.0, p3(0.0, 3.0, 0.0), 0.0, false);
        for id in ["spider", "bee", "ladybird", "ant", "strider"] {
            assert!(live(&w, id) > 0, "no {id} at noon");
        }
        assert_eq!(live(&w, "cricket"), 0, "crickets at noon");
        assert_eq!(live(&w, "snail"), 0, "snails on a dry day");
        for s in &w.swarms {
            for a in s.animals.iter().filter(|a| a.live && a.len <= 0.0) {
                match s.kind.id.as_str() {
                    "ant" => assert!((a.pos.y - 3.0).abs() < 0.01),
                    "strider" => assert!((a.pos.y - 3.4).abs() < 0.01, "strider off the water {}", a.pos.y),
                    "ladybird" => assert!((3.15..=3.51).contains(&a.pos.y), "ladybird off the stem {}", a.pos.y),
                    _ => {}
                }
            }
        }
        for _ in 0..60 {
            w.step(1.0 / 60.0, p3(0.0, 3.0, 0.0), 0.0, false, 720, 1.0, 1.0);
        }
        for _ in 0..120 {
            w.step(1.0 / 60.0, p3(0.0, 3.0, 0.0), 0.0, false, 720, 0.0, 1.0);
        }
        assert!(live(&w, "snail") > 0, "no snail after rain");
        for _ in 0..600 {
            w.step(1.0 / 60.0, p3(0.0, 3.0, 0.0), 0.0, false, 20 * 60, 0.0, 1.0);
        }
        assert!(live(&w, "cricket") > 0, "no cricket in the evening");
    }

    #[test]
    fn small_creatures_come_out_again_where_the_player_goes() {
        let mut w = garden(2);
        run(&mut w, 40.0, p3(0.0, 3.0, 0.0), 0.0, false);
        let there = p3(60.0, 3.0, 0.0);
        let ring: Vec<P3> = (0..16).map(|i| p3(60.0 + (i as f32 * 0.39).cos() * 10.0, 3.5, (i as f32 * 0.39).sin() * 10.0)).collect();
        for id in ["ladybird", "ant", "strider"] {
            w.set_seats(there, id, ring.clone());
        }
        w.water.clear();
        for i in 0..8 {
            for j in 0..8 {
                w.water.push(Spot { at: p3(52.0 + i as f32, 3.4, -9.0 + j as f32), depth: 0.3 });
            }
        }
        run(&mut w, 20.0, there, 0.0, false);
        for id in ["ladybird", "ant", "strider"] {
            assert!(live(&w, id) > 0, "no {id} at the second place");
        }
    }

    #[test]
    fn step_is_cheap() {
        let mut w = world(11);
        run(&mut w, 1.0, p3(0.0, 4.0, 0.0), 0.0, false);
        let started = Instant::now();
        run(&mut w, 10.0, p3(0.0, 4.0, 0.0), 3.0, false);
        assert!(started.elapsed().as_micros() / 600 < 300, "{:?}", started.elapsed());
    }
}
