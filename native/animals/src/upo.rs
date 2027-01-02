//! u6 우포의 새(10월 초). 자리는 덮개와 물 깊이로 정하고 저장하지 않는다. 버퍼 꼴은 life.rs 와 같아 같은 셰이더로 그린다.
use crate::life::{DABBLE, FLY, REST, STIR, WALK};
use crate::region::Land;

/// 종 차례: 흰뺨검둥오리, 청둥오리 수컷, 청둥오리 암컷, 쇠오리, 물닭, 논병아리, 중대백로, 쇠물닭, 큰기러기(물), 큰기러기(논), 따오기, 가물치(숨 쉬는 주둥이)
pub const COUNT: [usize; 11] = [24, 5, 5, 10, 7, 4, 5, 3, 9, 4, 4];
const SINK: [f32; 11] = [0.15, 0.145, 0.135, 0.092, 0.105, 0.095, 0.0, 0.09, 0.2, 0.0, 0.0];
const SPEED: [f32; 11] = [0.35, 0.35, 0.35, 0.5, 0.3, 0.3, 0.22, 0.28, 0.4, 0.25, 0.2];
const IBIS: usize = 10;
const SNAKE: usize = 11;
/// 가물치가 주둥이를 내밀고 있는 초
const GULP_S: f32 = 1.4;
const MOORHEN: usize = 7;
const GOOSE: usize = 8;
const PADDY: usize = 9;
const COOT: usize = 4;
const GREBE: usize = 5;
const EGRET: usize = 6;
const STEP: f32 = 8.0;
type Group = (usize, usize);
type View = (At, At, &'static [Group]);
/// 사람이 새를 보러 서는 두 곳(눈 자리, 바라보는 쪽 한 점)과 거기서 보일 무리
const VIEWS: [View; 2] = [
    ((-519.7, -162.2), (-519.7, -122.2), &[(0, 6), (1, 2), (2, 2), (4, 3), (8, 4)]), // 목포제방
    ((-562.0, -98.3), (-522.0, -98.3), &[(0, 4), (3, 5), (5, 1)]),                // 탐조대
];
const SIDE: usize = 256;

type At = (f32, f32);

fn dist(a: At, b: At) -> f32 {
    ((a.0 - b.0).powi(2) + (a.1 - b.1).powi(2)).sqrt()
}

struct Rng(u64);

impl Rng {
    fn f(&mut self) -> f32 {
        self.0 = self.0.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut h = self.0;
        h = (h ^ (h >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        h = (h ^ (h >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        ((h ^ (h >> 31)) >> 40) as f32 / (1u32 << 24) as f32
    }
    fn range(&mut self, a: f32, b: f32) -> f32 {
        a + (b - a) * self.f()
    }
}

pub struct Bird {
    pub kind: usize,
    pub at: At,
    pub y: f32,
    pub yaw: f32,
    pub mode: u8,
    progress: f32,
    wait: f32,
    from: (f32, f32, f32),
    to: (f32, f32, f32),
    len: f32,
    t: f32,
    arc: f32,
    /// 자맥질해 안 보이는 남은 시간
    pub under: f32,
    home: At,
    pub seed: f32,
}

pub struct Flock {
    cover: Vec<u8>,
    heights: Vec<f32>,
    surface: Vec<f32>,
    pub birds: Vec<Bird>,
    /// 종마다 머물 수 있는 자리
    spots: Vec<Vec<At>>,
    rng: Rng,
    /// 잉어가 튄 자리와 지난 시간
    splashes: Vec<(At, f32)>,
    next_splash: f32,
    seed: u64,
    /// 따오기가 와 있는가(날과 때로 정한다)
    ibis_here: bool,
    /// 가물치가 올라온 자리, 지난 시간, 머리 방향
    gulps: Vec<(At, f32, f32)>,
    next_gulp: f32,
}

impl Flock {
    fn land(&self) -> Land<'_> {
        Land { cover: &self.cover, heights: &self.heights, surface: &self.surface }
    }

    pub fn depth(&self, p: At) -> f32 {
        self.land().depth(p.0, p.1)
    }

    /// 그 종이 있을 수 있는 자리인가(물가까지 거리는 따로)
    fn fits(&self, kind: usize, p: At) -> bool {
        let d = self.depth(p);
        let c = self.land().cover_at(p.0, p.1);
        let around = |want: &[u8]| (0..8).any(|k| {
            let a = k as f32 * std::f32::consts::FRAC_PI_4;
            want.contains(&self.land().cover_at(p.0 + a.cos() * 10.0, p.1 + a.sin() * 10.0))
        });
        match kind {
            0..=2 => d > 0.1 && c <= 1,
            3 => d > 0.1 && c == 0 && around(&[1, 2]),
            COOT => d > 0.1 && ((c == 1 && around(&[2])) || (c == 2 && around(&[1]))),
            GREBE => d > 0.6 && c == 0,
            MOORHEN => d > 0.1 && (c == 2 || (c == 1 && around(&[2]))),
            GOOSE => d > 0.3 && c <= 1,
            PADDY => d == 0.0 && c == 5,
            IBIS => (d == 0.0 && c == 5) || (d > 0.0 && d <= 0.2 && (c == 2 || c == 4)),
            _ => (0.1..=0.35).contains(&d) && (c == 2 || c == 4 || around(&[2, 4])),
        }
    }

    pub fn new(cover: Vec<u8>, heights: Vec<f32>, surface: Vec<f32>, seed: u64, home: At) -> Option<Self> {
        if cover.len() != 513 * 513 || heights.len() != 513 * 513 || surface.len() != 128 * 128 {
            return None;
        }
        let mut s = Flock { cover, heights, surface, birds: Vec::new(), spots: vec![Vec::new(); COUNT.len()], rng: Rng(seed), splashes: Vec::new(), next_splash: 3.0, seed, ibis_here: false, gulps: Vec::new(), next_gulp: 8.0 };
        let at = |i: usize, j: usize| (-1024.0 + i as f32 * STEP + STEP * 0.5, -1024.0 + j as f32 * STEP + STEP * 0.5);
        // 물가에서 떨어진 거리(8 m 격자, 두 번 훑기)
        let mut shore = vec![0.0f32; SIDE * SIDE];
        for j in 0..SIDE {
            for i in 0..SIDE {
                shore[j * SIDE + i] = if s.depth(at(i, j)) > 0.0 { 999.0 } else { 0.0 };
            }
        }
        for pass in 0..2 {
            for k in 0..SIDE * SIDE {
                let n = if pass == 0 { k } else { SIDE * SIDE - 1 - k };
                let (i, j) = ((n % SIDE) as i32, (n / SIDE) as i32);
                let d = if pass == 0 { -1 } else { 1 };
                for (x, z, w) in [(i + d, j, STEP), (i, j + d, STEP), (i + d, j + d, STEP * 1.414), (i - d, j + d, STEP * 1.414)] {
                    if x >= 0 && z >= 0 && x < SIDE as i32 && z < SIDE as i32 {
                        let v = shore[z as usize * SIDE + x as usize] + w;
                        shore[n] = shore[n].min(v);
                    }
                }
            }
        }
        for j in 0..SIDE {
            for i in 0..SIDE {
                let p = at(i, j);
                let far = shore[j * SIDE + i];
                if far <= 0.0 {
                    if s.fits(PADDY, p) {
                        s.spots[PADDY].push(p);
                    }
                    // 뭍 가장자리의 아주 얕은 물은 격자 사이에 있다: 백로 자리만 네 쪽을 더 본다
                    for (dx, dz) in [(4.0, 0.0), (-4.0, 0.0), (0.0, 4.0), (0.0, -4.0)] {
                        let q = (p.0 + dx, p.1 + dz);
                        if s.fits(EGRET, q) {
                            s.spots[EGRET].push(q);
                        }
                    }
                    continue;
                }
                for kind in 0..COUNT.len() {
                    if kind <= 2 && !(15.0..=60.0).contains(&far) {
                        continue;
                    }
                    if kind == GOOSE && !(20.0..=150.0).contains(&far) {
                        continue;
                    }
                    if kind != PADDY && s.fits(kind, p) {
                        s.spots[kind].push(p);
                    }
                }
            }
        }
        // 무리: (종, 마리). 흰뺨검둥오리 첫 무리는 집 앞 물에 늘 있고, 절반은 집에서 300 m 안
        let mut anchors: Vec<At> = Vec::new();
        let groups: [(usize, usize); 22] = [(0, 5), (0, 4), (0, 3), (0, 2), (1, 2), (2, 2), (1, 1), (2, 1), (3, 5), (COOT, 2), (COOT, 2), (GREBE, 1), (GREBE, 1), (GREBE, 1), (EGRET, 2), (EGRET, 2), (EGRET, 1), (MOORHEN, 2), (MOORHEN, 1), (GOOSE, 5), (PADDY, 4), (IBIS, 4)];
        for (g, &(kind, n)) in groups.iter().enumerate() {
            let pool = &s.spots[kind];
            if pool.is_empty() {
                continue;
            }
            let center = if g == 0 {
                pool.iter().copied().min_by(|a, b| (dist(*a, home) - 45.0).abs().total_cmp(&(dist(*b, home) - 45.0).abs()))
            } else if (4..8).contains(&g) && !anchors.is_empty() {
                // 청둥오리는 흰뺨검둥오리와 섞인다
                let mate = anchors[(g - 4).min(anchors.len() - 1)];
                pool.iter().copied().min_by(|a, b| (dist(*a, mate) - 8.0).abs().total_cmp(&(dist(*b, mate) - 8.0).abs()))
            } else {
                let near: Vec<At> = pool.iter().copied().filter(|p| dist(*p, home) < 300.0 && anchors.iter().all(|a| dist(*a, *p) > 40.0)).collect();
                let apart: Vec<At> = pool.iter().copied().filter(|p| anchors.iter().all(|a| dist(*a, *p) > 40.0)).collect();
                let pick = if g % 2 == 1 && !near.is_empty() { &near } else if apart.is_empty() { pool } else { &apart };
                pick.get((s.rng.f() * pick.len() as f32) as usize % pick.len()).copied()
            };
            let Some(center) = center else { continue };
            anchors.push(center);
            s.flock(kind, n, center);
        }
        for (eye, look, flocks) in VIEWS {
            let mut taken: Vec<At> = Vec::new();
            for &(kind, n) in flocks {
                let open: Vec<At> = (0..SIDE * SIDE)
                    .map(|k| at(k % SIDE, k / SIDE))
                    .filter(|&p| s.seen(eye, look, p) && s.depth(p) > if kind == GREBE { 0.6 } else { 0.1 } && taken.iter().all(|a| dist(*a, p) > 9.0))
                    .collect();
                if open.is_empty() {
                    continue;
                }
                let center = open[(s.rng.f() * open.len() as f32) as usize % open.len()];
                taken.push(center);
                s.flock(kind, n, center);
            }
        }
        if s.birds.is_empty() { None } else { Some(s) }
    }

    /// 눈 자리에서 보는 쪽 28~62 m 의 열린 물이고, 사이에 줄·부들(덮개 2)이 없는가
    fn seen(&self, eye: At, look: At, p: At) -> bool {
        let d = dist(eye, p);
        let way = ((look.0 - eye.0) / dist(eye, look), (look.1 - eye.1) / dist(eye, look));
        if !(28.0..=62.0).contains(&d) || ((p.0 - eye.0) * way.0 + (p.1 - eye.1) * way.1) / d < 0.86 || self.land().cover_at(p.0, p.1) > 1 {
            return false;
        }
        (1..(d / 3.0) as usize).all(|i| {
            let t = i as f32 * 3.0 / d;
            self.land().cover_at(eye.0 + (p.0 - eye.0) * t, eye.1 + (p.1 - eye.1) * t) != 2
        })
    }

    /// 한 곳에 n 마리
    fn flock(&mut self, kind: usize, n: usize, center: At) {
        for _ in 0..n {
            let mut p = center;
            for _ in 0..40 {
                let q = (center.0 + self.rng.range(-4.0, 4.0), center.1 + self.rng.range(-4.0, 4.0));
                if self.fits(kind, q) {
                    p = q;
                    break;
                }
            }
            let y = self.stand(kind, p);
            let seed = self.rng.f();
            let (yaw, wait) = (self.rng.range(-std::f32::consts::PI, std::f32::consts::PI), self.rng.range(0.0, 3.0));
            self.birds.push(Bird { kind, at: p, y, yaw, mode: REST, progress: 0.0, wait, from: (0.0, 0.0, 0.0), to: (0.0, 0.0, 0.0), len: 0.0, t: 0.0, arc: 0.0, under: 0.0, home: center, seed });
        }
    }

    /// 발 높이: 헤엄치는 새는 물낯, 백로는 바닥
    fn stand(&self, kind: usize, p: At) -> f32 {
        if kind == EGRET || kind == PADDY || kind == IBIS { self.land().height(p.0, p.1) } else { self.land().level(p.0, p.1) }
    }

    fn launch(b: &mut Bird, to: At, y: f32, time: f32, arc: f32, mode: u8) {
        b.from = (b.at.0, b.y, b.at.1);
        b.to = (to.0, y, to.1);
        b.len = time.max(0.1);
        b.t = 0.0;
        b.arc = arc;
        b.mode = mode;
        b.yaw = (to.0 - b.at.0).atan2(to.1 - b.at.1);
    }

    /// 물길이 내내 이어지는가
    fn wet_way(&self, kind: usize, a: At, b: At) -> bool {
        let n = (dist(a, b) / 2.0).ceil().max(1.0) as usize;
        (1..=n).all(|i| {
            let t = i as f32 / n as f32;
            let d = self.depth((a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t));
            match kind {
                EGRET => d > 0.0 && d <= 0.4,
                PADDY => d == 0.0,
                IBIS => d <= 0.25,
                _ => d > 0.1,
            }
        })
    }

    /// 사람에게서 멀어지는 쪽의 헤엄(걸음) 자리
    fn away(&mut self, kind: usize, at: At, player: At) -> Option<At> {
        let base = (at.1 - player.1).atan2(at.0 - player.0);
        for k in 0..12 {
            let a = base + self.rng.range(-0.3, 0.3) + [0.0, 0.5, -0.5, 1.0, -1.0, 1.5, -1.5][k % 7];
            let r = self.rng.range(3.0, 7.0);
            let q = (at.0 + a.cos() * r, at.1 + a.sin() * r);
            if self.wet_way(kind, at, q) && dist(q, player) > dist(at, player) {
                return Some(q);
            }
        }
        None
    }

    pub fn step(&mut self, dt: f32, player: At, sneaking: bool) {
        let quiet = if sneaking { 0.5 } else { 1.0 };
        // 가물치가 가끔 숨을 쉬러 올라온다: 수초가 있는 45 m 안의 물
        self.gulps.retain_mut(|g| {
            g.1 += dt;
            g.1 < GULP_S
        });
        self.next_gulp -= dt;
        if self.next_gulp <= 0.0 {
            self.next_gulp = self.rng.range(12.0, 35.0);
            for _ in 0..40 {
                let (a, r) = (self.rng.range(0.0, std::f32::consts::TAU), self.rng.range(5.0, 30.0));
                let q = (player.0 + a.cos() * r, player.1 + a.sin() * r);
                if self.depth(q) > 0.35 && (1..=2).contains(&self.land().cover_at(q.0, q.1)) {
                    self.gulps.push((q, 0.0, self.rng.range(0.0, std::f32::consts::TAU)));
                    self.splashes.push((q, 0.0));
                    break;
                }
            }
        }
        // 잉어가 가끔 튄다: 사람 둘레 45 m 안의 얕지 않은 물
        self.splashes.retain_mut(|s| {
            s.1 += dt;
            s.1 < 1.6
        });
        self.next_splash -= dt;
        if self.next_splash <= 0.0 {
            self.next_splash = self.rng.range(1.5, 6.0);
            for _ in 0..12 {
                let (a, r) = (self.rng.range(0.0, std::f32::consts::TAU), self.rng.range(8.0, 45.0));
                let q = (player.0 + a.cos() * r, player.1 + a.sin() * r);
                if self.depth(q) > 0.35 {
                    self.splashes.push((q, 0.0));
                    break;
                }
            }
        }
        // 한 마리가 날면 같은 무리(같은 집)가 함께 난다
        let flush = |k: usize| match k { 0..=2 => 14.0, 3 => 22.0, EGRET => 30.0, GOOSE | PADDY => 60.0, IBIS => 50.0, _ => 0.0 } * quiet;
        let startled: Vec<At> = self.birds.iter().filter(|b| b.mode != FLY && dist(b.at, player) < flush(b.kind)).map(|b| b.home).collect();
        for home in startled {
            let idx: Vec<usize> = (0..self.birds.len()).filter(|&i| self.birds[i].home == home && self.birds[i].mode != FLY).collect();
            let Some(&first) = idx.first() else { continue };
            let kind = self.birds[first].kind;
            let reach = flush(kind);
            let far: Vec<At> = self.spots[kind].iter().copied().filter(|p| dist(*p, player) > reach + 20.0 && (25.0..150.0).contains(&dist(*p, home))).collect();
            let far = if far.is_empty() { self.spots[kind].iter().copied().filter(|p| dist(*p, player) > reach + 10.0).collect() } else { far };
            if far.is_empty() {
                continue;
            }
            let land = far[(self.rng.f() * far.len() as f32) as usize % far.len()];
            for i in idx {
                let mut q = land;
                for _ in 0..20 {
                    let p = (land.0 + self.rng.range(-2.5, 2.5), land.1 + self.rng.range(-2.5, 2.5));
                    if self.fits(kind, p) {
                        q = p;
                        break;
                    }
                }
                let y = self.stand(kind, q);
                let time = dist(self.birds[i].at, q) / 8.0 + self.rng.range(0.4, 0.9);
                let arc = 1.5 + dist(self.birds[i].at, q) * 0.08;
                let b = &mut self.birds[i];
                Self::launch(b, q, y, time, arc, FLY);
                b.home = land;
            }
        }
        for i in 0..self.birds.len() {
            let (kind, at, under) = (self.birds[i].kind, self.birds[i].at, self.birds[i].under);
            if under > 0.0 {
                self.birds[i].under = under - dt;
                continue;
            }
            if self.birds[i].len > 0.0 {
                let b = &mut self.birds[i];
                b.t += dt / b.len;
                let t = b.t.min(1.0);
                b.at = (b.from.0 + (b.to.0 - b.from.0) * t, b.from.2 + (b.to.2 - b.from.2) * t);
                b.y = b.from.1 + (b.to.1 - b.from.1) * t + (t * std::f32::consts::PI).sin() * b.arc;
                b.progress = (b.progress + dt * 2.0).fract();
                if (kind == EGRET || kind == PADDY || kind == IBIS) && b.mode == WALK {
                    b.y = Land { cover: &self.cover, heights: &self.heights, surface: &self.surface }.height(b.at.0, b.at.1);
                }
                if b.t >= 1.0 {
                    (b.len, b.mode, b.progress, b.wait) = (0.0, REST, 0.0, 0.5);
                }
                continue;
            }
            let d = dist(at, player);
            // 논병아리는 자맥질해 5~12 m 떨어진 데서 나온다. 놀라지 않아도 가끔 한다
            if kind == GREBE && (d < 20.0 * quiet || self.rng.f() < dt * 0.04) {
                for _ in 0..24 {
                    let (a, r) = (self.rng.range(0.0, std::f32::consts::TAU), self.rng.range(5.0, 12.0));
                    let q = (at.0 + a.cos() * r, at.1 + a.sin() * r);
                    if self.fits(GREBE, q) && dist(q, player) > d.min(20.0) {
                        let y = self.stand(kind, q);
                        let under = self.rng.range(2.5, 6.0);
                        let b = &mut self.birds[i];
                        (b.at, b.y, b.under, b.mode, b.wait) = (q, y, under, REST, 1.0);
                        break;
                    }
                }
                continue;
            }
            let shy = match kind { 0..=2 => 22.0, COOT | MOORHEN => 18.0, _ => 0.0 } * quiet;
            if d < shy {
                if let Some(q) = self.away(kind, at, player) {
                    let y = self.stand(kind, q);
                    let time = dist(at, q) / (SPEED[kind] * 2.5);
                    let b = &mut self.birds[i];
                    Self::launch(b, q, y, time, 0.0, WALK);
                    b.home = if dist(b.home, q) > 12.0 { q } else { b.home };
                    continue;
                }
            }
            let wary = match kind { 0..=2 => 35.0 * quiet, EGRET => 45.0 * quiet, GOOSE | PADDY => 100.0 * quiet, IBIS => 80.0 * quiet, _ => 0.0 };
            let b = &mut self.birds[i];
            b.wait -= dt;
            if b.mode == DABBLE || b.mode == STIR {
                b.progress = (b.progress + dt / 2.2).min(1.0);
            }
            if d < wary {
                // 고개를 들고 사람 쪽을 본다
                (b.mode, b.progress) = (REST, 0.0);
                b.yaw = (player.0 - b.at.0).atan2(player.1 - b.at.1) + 1.2;
                continue;
            }
            if b.wait > 0.0 {
                continue;
            }
            (b.mode, b.progress) = (REST, 0.0);
            b.wait = self.rng.range(1.0, 5.0);
            let r = self.rng.f();
            if r < 0.2 && (kind <= 3 || kind == EGRET || kind == GOOSE || kind == IBIS) {
                let b = &mut self.birds[i];
                b.mode = if kind == EGRET { STIR } else { DABBLE };
                b.wait = 2.2;
            } else if r < if kind == EGRET { 0.45 } else { 0.75 } {
                let home = self.birds[i].home;
                for _ in 0..8 {
                    let q = (home.0 + self.rng.range(-4.5, 4.5), home.1 + self.rng.range(-4.5, 4.5));
                    if dist(at, q) > 0.6 && self.fits(kind, q) && self.wet_way(kind, at, q) {
                        let y = self.stand(kind, q);
                        let time = dist(at, q) / SPEED[kind];
                        Self::launch(&mut self.birds[i], q, y, time, 0.0, WALK);
                        break;
                    }
                }
            }
        }
    }

    /// 한 종의 MultiMesh 버퍼(life.rs 와 같은 16칸)
    /// 따오기: 하루 한두 번(아침, 때로 저녁에도) 한 시간 남짓 들른다
    pub fn set_clock(&mut self, day: i64, minute: i64) {
        let mut r = Rng(self.seed ^ (day as u64).wrapping_mul(0x9E37_79B9_7F4A_7C15));
        let morning = r.range(400.0, 540.0) as i64;
        let evening = r.range(960.0, 1050.0) as i64;
        let both = r.range(0.0, 1.0) < 0.4;
        let first_is_morning = r.range(0.0, 1.0) < 0.6;
        let at = |start: i64| (start..start + 75).contains(&minute);
        self.ibis_here = if both { at(morning) || at(evening) } else { at(if first_is_morning { morning } else { evening }) };
    }

    pub fn buffer(&self, kind: usize) -> Vec<f32> {
        let mut out = Vec::new();
        if kind == IBIS && !self.ibis_here {
            return out;
        }
        if kind == SNAKE {
            for &(at, age, yaw) in &self.gulps {
                // 올라왔다가 다시 가라앉는다
                let up = (age / GULP_S * std::f32::consts::PI).sin().max(0.0);
                let y = self.land().level(at.0, at.1) - 0.06 * (1.0 - up);
                let (sn, cs) = yaw.sin_cos();
                out.extend_from_slice(&[cs, 0.0, sn, at.0, 0.0, 1.0, 0.0, y, -sn, 0.0, cs, at.1, 0.0, 0.0, 0.0, 0.0]);
            }
            return out;
        }
        for b in self.birds.iter().filter(|b| b.kind == kind) {
            let k = if b.under > 0.0 { 0.0 } else { 1.0 };
            let (sn, cs) = b.yaw.sin_cos();
            let sink = if b.mode != FLY { SINK[kind] } else { 0.0 };
            out.extend_from_slice(&[cs * k, 0.0, sn * k, b.at.0, 0.0, k, 0.0, b.y - sink, -sn * k, 0.0, cs * k, b.at.1]);
            out.extend_from_slice(&[b.mode as f32, b.progress, if b.mode == FLY { 1.0 } else { 0.0 }, b.seed]);
        }
        out
    }

    /// 물고기가 튄 둥근 물결: 줄마다 자리 12칸(커지는 크기) + 빛깔 4(옅어짐)
    pub fn splashes(&self) -> Vec<f32> {
        let mut out = Vec::new();
        for &(at, age) in &self.splashes {
            let k = 0.15 + age * 0.7;
            let y = self.land().level(at.0, at.1) + 0.035;
            out.extend_from_slice(&[k, 0.0, 0.0, at.0, 0.0, 1.0, 0.0, y, 0.0, 0.0, k, at.1]);
            out.extend_from_slice(&[1.0, 1.0, 1.0, (1.0 - age / 1.6).max(0.0)]);
        }
        out
    }

    /// 헤엄치는 새 뒤의 V 물결: 새 수만큼, 멈춘 새는 크기 0
    pub fn wakes(&self) -> Vec<f32> {
        let mut out = Vec::new();
        for b in self.birds.iter().filter(|b| b.kind != EGRET && b.kind != PADDY && b.kind != IBIS) {
            let k = if b.under <= 0.0 && b.mode == WALK && b.len > 0.0 { 1.0 } else { 0.0 };
            let (sn, cs) = b.yaw.sin_cos();
            let y = self.land().level(b.at.0, b.at.1) + 0.035;
            let y = if y.is_finite() { y } else { b.y };
            out.extend_from_slice(&[cs * k, 0.0, sn * k, b.at.0, 0.0, k, 0.0, y, -sn * k, 0.0, cs * k, b.at.1]);
        }
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn lake(seed: u64) -> Flock {
        let mut cover = vec![0u8; 513 * 513];
        let mut heights = vec![0.0f32; 513 * 513];
        for k in 0..513 * 513 {
            let x = (k % 513) as f32 * 4.0 - 1024.0;
            let off = -x; // 물가(x = 0)에서 물 쪽 거리
            heights[k] = if off > 0.0 { 10.0 - (off * 0.025).min(1.6) } else { 10.5 };
            cover[k] = if off < -30.0 { 5 } else if off <= 0.0 { 4 } else if off < 12.0 { 2 } else if off < 40.0 { 1 } else { 0 };
        }
        let surface = (0..128 * 128).map(|k| if k % 128 < 64 { 10.0 } else { f32::NAN }).collect();
        Flock::new(cover, heights, surface, seed, (-30.0, 0.0)).expect("호수에 새가 없다")
    }

    const AWAY: At = (900.0, 900.0);

    #[test]
    fn counts_and_water() {
        let mut f = lake(3);
        for (kind, n) in COUNT.iter().enumerate() {
            assert_eq!(f.birds.iter().filter(|b| b.kind == kind).count(), *n, "종 {kind}");
        }
        for _ in 0..60 * 90 {
            f.step(1.0 / 30.0, AWAY, false);
            for b in &f.birds {
                if b.mode == FLY {
                    continue;
                }
                let d = f.depth(b.at);
                if b.kind == PADDY {
                    assert!(d == 0.0, "논 기러기가 물에 {d}");
                } else if b.kind == IBIS {
                    assert!(d <= 0.25, "따오기가 깊은 물에 {d}");
                } else if b.kind == EGRET {
                    assert!(d > 0.0 && d <= 0.4, "백로가 {d} m 물에");
                } else {
                    assert!(d > 0.1, "새가 뭍에 {:?} {d}", b.at);
                }
            }
        }
    }

    #[test]
    fn fish_splash_on_water_only() {
        let mut f = lake(3);
        let mut seen = 0;
        for _ in 0..900 {
            f.step(1.0 / 30.0, (-20.0, 0.0), false);
            for row in f.splashes().chunks(16) {
                seen += 1;
                assert!(f.depth((row[3], row[11])) > 0.35);
            }
        }
        assert!(seen > 0, "30초 동안 한 번도 안 튐");
    }

    #[test]
    fn ibis_visits_once_or_twice_a_day() {
        let mut f = lake(5);
        let mut most = 0;
        for day in 0..30 {
            let mut visits = 0;
            let mut was = false;
            for minute in 0..1440 {
                f.set_clock(day, minute);
                let now = f.ibis_here;
                visits += (now && !was) as i32;
                was = now;
            }
            assert!((1..=2).contains(&visits), "{day}일에 {visits}번");
            most = most.max(visits);
        }
        assert_eq!(most, 2);
        f.set_clock(0, 0);
        assert!(f.buffer(IBIS).is_empty(), "밤에는 없다");
    }

    #[test]
    fn same_seed_same_place() {
        let (a, b, c) = (lake(5), lake(5), lake(6));
        assert_eq!(a.buffer(0), b.buffer(0));
        assert_ne!(a.buffer(0), c.buffer(0));
    }

    #[test]
    fn they_react_to_the_player() {
        let mut f = lake(3);
        let duck = f.birds[0].at;
        f.step(0.05, (duck.0 + 10.0, duck.1), false);
        assert_eq!(f.birds[0].mode, FLY, "10 m 앞에서 안 날아오름");
        let mut f = lake(3);
        let duck = f.birds[0].at;
        // 한 무리에서 사람 쪽 끝의 새가 19 m (가까운 새가 있으면 함께 날아 버린다)
        let edge = f.birds.iter().filter(|b| b.home == f.birds[0].home).map(|b| b.at.0).fold(f32::MIN, f32::max);
        let player = (edge + 19.0, duck.1);
        for _ in 0..90 {
            f.step(1.0 / 30.0, player, false);
        }
        assert!(f.birds[0].mode != FLY && dist(f.birds[0].at, player) > 20.0, "19 m 앞에서 안 멀어짐 {}", dist(f.birds[0].at, player));
        let mut f = lake(3);
        let g = f.birds.iter().position(|b| b.kind == GREBE).unwrap();
        let at = f.birds[g].at;
        f.step(0.05, (at.0 + 15.0, at.1), false);
        assert!(f.birds[g].under > 0.0 && (5.0..=12.5).contains(&dist(at, f.birds[g].at)), "논병아리가 자맥질 안 함");
    }
}
