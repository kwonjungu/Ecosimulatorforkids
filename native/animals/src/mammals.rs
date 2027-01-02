//! t84 고라니 다섯과 멧돼지 세 마리. 수와 시간대는 plans/korea/experts_0101/FINAL.md.
//! 자리(사는 곳, 잠자리, 흔적)는 섬 씨앗과 생물군계 표로 정하고 저장하지 않는다. 땅 높이는 GDScript 가 잰다.
//! 눈앞에서 생기거나 옮겨 뛰지 않는다: 늘 걸어서 오간다.
use godot::prelude::*;

const CELL: f32 = 16.0;
const SIZE: i32 = 128;
const ORIGIN: f32 = -1024.0;
const MEADOW: u8 = 3;
const FOREST: u8 = 4;
const ESTUARY: u8 = 2;
const FRESH: u8 = 6;
const SEA: u8 = 255;

/// 동작 번호. render/beasts.gd 의 CLIPS 와 같은 차례
const IDLE: u8 = 0;
const WALK: u8 = 1;
const RUN: u8 = 2;
const EAT: u8 = 3;
const ALERT: u8 = 4;
const SLEEP: u8 = 5;

/// 종: 0 암고라니, 1 수고라니, 2 새끼 고라니, 3 어미 멧돼지, 4 어린 멧돼지
const KIND: [u8; 8] = [0, 2, 1, 1, 0, 3, 4, 4];
/// 따르는 우두머리(자기 자신이면 우두머리)
const LEAD: [usize; 8] = [0, 0, 2, 3, 4, 5, 5, 5];
const GROUPS: [usize; 5] = [0, 2, 3, 4, 5];

const DEER_FREEZE: f32 = 35.0;
const DEER_FLEE: f32 = 25.0;
const BOAR_LEAVE: f32 = 50.0;

#[derive(Clone, Copy, Default, PartialEq, Debug)]
pub struct P {
    pub x: f32,
    pub z: f32,
}

impl P {
    fn dist(self, o: P) -> f32 {
        ((self.x - o.x).powi(2) + (self.z - o.z).powi(2)).sqrt()
    }
    fn add(self, x: f32, z: f32) -> P {
        P { x: self.x + x, z: self.z + z }
    }
}

fn mix(a: u64) -> u64 {
    let mut h = a.wrapping_add(0x9E3779B97F4A7C15);
    h = (h ^ (h >> 30)).wrapping_mul(0xBF58476D1CE4E5B9);
    h = (h ^ (h >> 27)).wrapping_mul(0x94D049BB133111EB);
    h ^ (h >> 31)
}

fn unit(a: u64) -> f32 {
    (mix(a) >> 40) as f32 / 16777216.0
}

pub struct Land {
    biome: Vec<u8>,
    paths: Vec<P>,
}

impl Land {
    fn at(&self, p: P) -> u8 {
        let cx = ((p.x - ORIGIN) / CELL).floor() as i32;
        let cz = ((p.z - ORIGIN) / CELL).floor() as i32;
        if cx < 0 || cz < 0 || cx >= SIZE || cz >= SIZE {
            return SEA;
        }
        self.biome[(cz * SIZE + cx) as usize]
    }
    pub fn walkable(&self, p: P) -> bool {
        let b = self.at(p);
        b != SEA && b != FRESH
    }
    pub fn path_dist(&self, p: P) -> f32 {
        self.paths.iter().fold(f32::MAX, |m, q| m.min(p.dist(*q)))
    }
    /// 칸 둘레(3x3)에 그 생물군계가 있는가
    fn near(&self, p: P, b: u8) -> bool {
        (-1..=1).any(|i| (-1..=1).any(|j| self.at(p.add(i as f32 * CELL, j as f32 * CELL)) == b))
    }
}

/// 조건에 맞는 칸 가운데를 씨앗 차례로 훑어, 서로 gap 넘게 떨어진 n 곳을 고른다. 모자라면 gap 을 줄인다
fn pick(
    land: &Land,
    seed: u64,
    n: usize,
    gap: f32,
    taken: &[P],
    ok: impl Fn(&Land, P) -> bool,
) -> Vec<P> {
    let mut c: Vec<(u64, P)> = Vec::new();
    for cz in 0..SIZE {
        for cx in 0..SIZE {
            let p = P {
                x: ORIGIN + (cx as f32 + 0.5) * CELL,
                z: ORIGIN + (cz as f32 + 0.5) * CELL,
            };
            if land.walkable(p) && ok(land, p) {
                c.push((mix(seed ^ ((cz * SIZE + cx) as u64) << 8), p));
            }
        }
    }
    c.sort_by_key(|e| e.0);
    let mut out: Vec<P> = Vec::new();
    let mut g = gap;
    while out.len() < n && g > 8.0 {
        for (_, p) in &c {
            if out.len() < n && out.iter().chain(taken).all(|q| q.dist(*p) >= g) {
                out.push(*p);
            }
        }
        g *= 0.7;
    }
    out
}

#[derive(Clone, Copy, Default)]
struct One {
    at: P,
    yaw: f32,
    clip: u8,
    speed: f32,
    goal: P,
    go: f32,
    until: f32,
    mode: u8,
}

const CALM: u8 = 0;
const FLEE: u8 = 1;
const LOOK_BACK: u8 = 2;

pub struct Herd {
    land: Land,
    seed: u64,
    pub feed: [P; 5],
    pub bed: [P; 5],
    pub traces: Vec<(u8, P, f32, f32)>,
    one: [One; 8],
    time: f32,
    minute: i64,
    count: u64,
    pub little: Littles,
}

fn active(group: usize, minute: i64) -> bool {
    let m = minute.rem_euclid(1440);
    if group == 4 {
        // 멧돼지 04~07, 18~23시
        (240..420).contains(&m) || (1080..1380).contains(&m)
    } else if group == 2 {
        // 한 마리는 낮에도 그늘에서 먹이 자리로 옮겨 다닌다
        (330..480).contains(&m) || (600..960).contains(&m) || (1020..1320).contains(&m)
    } else {
        (330..480).contains(&m) || (1020..1320).contains(&m)
    }
}

impl Herd {
    pub fn new(seed: u64, biome: Vec<u8>, paths: Vec<P>, home: P) -> Option<Herd> {
        if biome.len() != (SIZE * SIZE) as usize {
            return None;
        }
        let land = Land { biome, paths };
        // 고라니: 논둑, 갈대밭(하구, 민물가), 숲 가장자리. 길에서 30~80 m 라 걷다 보면 보인다
        let edge = |l: &Land, p: P| {
            let b = l.at(p);
            (b == MEADOW || b == ESTUARY)
                && (l.near(p, FOREST) || l.near(p, FRESH) || l.near(p, ESTUARY))
                && (30.0..80.0).contains(&l.path_dist(p))
                && p.dist(home) > 60.0
        };
        let mut deer = pick(&land, seed ^ 11, 4, 150.0, &[], edge);
        if deer.len() < 4 {
            let more = pick(&land, seed ^ 12, 4 - deer.len(), 100.0, &deer, |l, p| {
                l.at(p) == MEADOW && p.dist(home) > 60.0
            });
            deer.extend(more);
        }
        // 멧돼지: 먹는 곳은 길에서 55~70 m 숲, 잠자리는 길에서 60 m 넘는 덤불
        let mut boar = pick(&land, seed ^ 21, 1, 100.0, &deer, |l, p| {
            l.at(p) == FOREST && (55.0..70.0).contains(&l.path_dist(p)) && p.dist(home) > 120.0
        });
        if boar.is_empty() {
            boar = pick(&land, seed ^ 22, 1, 60.0, &deer, |l, p| {
                l.at(p) == FOREST && l.path_dist(p) > 40.0
            });
        }
        let boar_feed = *boar.first()?;
        if deer.len() < 4 {
            return None;
        }
        let bed_of = |from: P, clear: f32, salt: u64| {
            pick(&land, seed ^ salt, 60, 20.0, &[], |l, p| {
                let d = p.dist(from);
                (20.0..160.0).contains(&d) && l.path_dist(p) > clear
            })
            .into_iter()
            .min_by(|a, b| {
                // 숲과 가까운 곳 먼저
                let cost = |p: P| p.dist(from) + if land.near(p, FOREST) { 0.0 } else { 80.0 };
                cost(*a).total_cmp(&cost(*b))
            })
            .unwrap_or(from)
        };
        let feed = [deer[0], deer[1], deer[2], deer[3], boar_feed];
        let bed = [
            bed_of(feed[0], 30.0, 31),
            bed_of(feed[1], 30.0, 32),
            bed_of(feed[2], 30.0, 33),
            bed_of(feed[3], 30.0, 34),
            bed_of(feed[4], 60.0, 35),
        ];
        let traces = traces(&land, seed, boar_feed, feed);
        let little = Littles::new(&land, seed, home);
        Some(Herd {
            little,
            land,
            seed,
            feed,
            bed,
            traces,
            one: [One::default(); 8],
            time: 0.0,
            minute: i64::MIN,
            count: 0,
        })
    }

    fn roll(&mut self, i: usize) -> f32 {
        self.count += 1;
        unit(self.seed ^ (i as u64) << 48 ^ self.count)
    }

    /// 켰을 때와 시간이 훌쩍 간 때(잠)만 자리를 다시 놓는다. 사람 60 m 안이면 잠자리에 놓는다
    fn place(&mut self, player: P, minute: i64) {
        for (g, &lead) in GROUPS.iter().enumerate() {
            let on = active(g, minute);
            let mut at = if on { self.feed[g] } else { self.bed[g] };
            if at.dist(player) < 60.0 {
                at = self.bed[g];
            }
            for (i, &l) in LEAD.iter().enumerate() {
                if l != lead {
                    continue;
                }
                let k = (i - lead) as f32;
                let spot = at.add(k * 1.6, k * 0.9);
                self.one[i] = One {
                    at: if self.land.walkable(spot) { spot } else { at },
                    yaw: unit(self.seed ^ i as u64) * std::f32::consts::TAU,
                    clip: if on { IDLE } else { SLEEP },
                    goal: at,
                    ..One::default()
                };
            }
        }
    }

    fn away(&self, from: P, player: P, far: f32, toward: P) -> Option<P> {
        let base = (from.z - player.z).atan2(from.x - player.x);
        let mut best: Option<(f32, P)> = None;
        for k in [0.0f32, 0.4, -0.4, 0.8, -0.8, 1.3, -1.3] {
            let a = base + k;
            let p = from.add(a.cos() * far, a.sin() * far);
            if !self.land.walkable(p) || !self.land.walkable(from.add(a.cos() * far * 0.5, a.sin() * far * 0.5)) {
                continue;
            }
            let score = k.abs() * 20.0 + p.dist(toward) * 0.2;
            if best.is_none_or(|b| score < b.0) {
                best = Some((score, p));
            }
        }
        best.map(|b| b.1)
    }

    pub fn step(&mut self, dt: f32, player: P, minute: i64) {
        if self.minute == i64::MIN || (minute - self.minute).abs() > 10 {
            self.place(player, minute);
        }
        self.minute = minute;
        self.time += dt;
        for (g, &lead) in GROUPS.iter().enumerate() {
            self.lead(g, lead, dt, player, minute);
        }
        for (i, &lead) in LEAD.iter().enumerate() {
            if lead != i {
                self.follow(i, lead, dt);
            }
        }
    }

    fn lead(&mut self, g: usize, i: usize, dt: f32, player: P, minute: i64) {
        let boar = g == 4;
        let mut a = self.one[i];
        let d = a.at.dist(player);
        let on = active(g, minute);
        let home = if on { self.feed[g] } else { self.bed[g] };
        let near = if boar { BOAR_LEAVE } else { DEER_FLEE };
        // 사람
        if d < near && a.mode != FLEE {
            let to = self.away(a.at, player, if boar { 30.0 } else { 50.0 }, self.bed[g]);
            match to {
                Some(p) => {
                    a.mode = FLEE;
                    a.goal = p;
                    a.go = if boar { 1.6 } else { 4.2 };
                }
                None => {
                    // 몰렸으면 서서 사람을 본다. 덤비지 않는다
                    a.mode = LOOK_BACK;
                    a.go = 0.0;
                    a.clip = ALERT;
                    a.yaw = yaw_to(a.at, player);
                    a.until = self.time + 3.0;
                }
            }
        } else if !boar && d < DEER_FREEZE && a.mode == CALM {
            a.go = 0.0;
            a.clip = ALERT;
            a.yaw = yaw_to(a.at, player);
            a.until = self.time + 1.5;
        }
        match a.mode {
            FLEE => {
                if a.at.dist(a.goal) < 1.0 {
                    a.mode = LOOK_BACK;
                    a.go = 0.0;
                    a.clip = ALERT;
                    a.yaw = yaw_to(a.at, player);
                    a.until = self.time + 4.0;
                }
            }
            LOOK_BACK => {
                if self.time >= a.until {
                    a.mode = CALM;
                }
            }
            _ => {
                if a.go > 0.0 {
                    if a.at.dist(a.goal) < 0.6 {
                        a.go = 0.0;
                        a.until = self.time;
                    }
                } else if self.time >= a.until {
                    if a.at.dist(home) > 14.0 {
                        // 먹이 자리와 잠자리 사이는 걸어간다
                        a.goal = home;
                        a.go = if boar { 0.8 } else { 0.9 };
                    } else if !on {
                        a.clip = SLEEP;
                        a.until = self.time + 20.0;
                    } else {
                        let r = self.roll(i);
                        if r < 0.5 {
                            a.clip = EAT;
                            a.until = self.time + 8.0 + self.roll(i) * 17.0;
                        } else if r < 0.75 {
                            a.clip = if r < 0.6 { ALERT } else { IDLE };
                            a.until = self.time + 3.0 + self.roll(i) * 5.0;
                        } else {
                            let an = self.roll(i) * std::f32::consts::TAU;
                            let p = home.add(an.cos() * 9.0 * self.roll(i), an.sin() * 9.0 * self.roll(i));
                            if self.land.walkable(p) {
                                a.goal = p;
                                a.go = if boar { 0.5 } else { 0.6 };
                            }
                        }
                    }
                }
            }
        }
        travel(&self.land, &mut a, dt, boar);
        self.one[i] = a;
    }

    fn follow(&mut self, i: usize, lead: usize, dt: f32) {
        let l = self.one[lead];
        let mut a = self.one[i];
        let k = (i - lead) as f32;
        // 우두머리 뒤 옆
        let (fx, fz) = forward(l.yaw);
        let side = if (i - lead) % 2 == 1 { 1.0 } else { -1.0 };
        let seat = l.at.add(-fx * 1.4 * k + fz * 0.9 * side, -fz * 1.4 * k - fx * 0.9 * side);
        a.goal = if self.land.walkable(seat) { seat } else { l.at };
        let gap = a.at.dist(a.goal);
        if l.go > 0.0 || gap > if a.go > 0.0 { 0.5 } else { 2.5 } {
            let top = l.go.max(0.7);
            a.go = if gap > 3.0 { top * 1.35 } else if gap < 0.6 { 0.0 } else { top };
        } else {
            a.go = 0.0;
            if self.time >= a.until {
                let r = self.roll(i);
                a.clip = match l.clip {
                    SLEEP => SLEEP,
                    ALERT => ALERT,
                    _ if r < 0.55 => EAT,
                    _ => IDLE,
                };
                a.until = self.time + 2.0 + r * 6.0;
            }
            if l.clip == SLEEP || l.clip == ALERT {
                a.clip = l.clip;
            }
        }
        travel(&self.land, &mut a, dt, KIND[i] >= 3);
        self.one[i] = a;
    }

    pub fn step_small(&mut self, dt: f32, player: P, minute: i64) -> Vec<f32> {
        self.little.step(&self.land, dt, player, minute);
        self.little.rows()
    }

    pub fn rows(&self) -> Vec<f32> {
        let mut out = Vec::with_capacity(8 * 6);
        for (i, a) in self.one.iter().enumerate() {
            out.extend([a.at.x, a.at.z, a.yaw, a.clip as f32, a.speed, KIND[i] as f32]);
        }
        out
    }
}

// t76 작은 짐승: 다람쥐 넷(0..4), 너구리 둘(4..6), 고양이 둘(6..8). 줄의 종 번호는 5, 6, 7
const SMALL: [u8; 8] = [5, 5, 5, 5, 6, 6, 7, 7];
const CHIP_SCARE: f32 = 6.0;
const DOG_FREEZE: f32 = 15.0;
const DOG_FLEE: f32 = 8.0;
const CAT_LOOK: f32 = 4.0;

#[derive(Clone, Copy, Default)]
pub struct Little {
    one: One,
    /// 굴이나 돌 틈에 들어가 보이지 않는다(다람쥐만)
    hidden: bool,
    den: P,
    home: P,
}

pub struct Littles {
    seed: u64,
    pub all: [Little; 8],
    time: f32,
    minute: i64,
    count: u64,
    last: Option<P>,
    /// 사람의 빠르기(m/s). 고양이는 빨리 다가오면 비킨다
    pace: f32,
}

fn chip_day(m: i64) -> bool {
    (360..1080).contains(&m.rem_euclid(1440))
}

fn dog_night(m: i64) -> bool {
    let m = m.rem_euclid(1440);
    !(300..1140).contains(&m)
}

impl Littles {
    fn new(land: &Land, seed: u64, house: P) -> Littles {
        let mut all = [Little::default(); 8];
        // 다람쥐: 길에서 3~25 m 인 낮은 숲 바닥. 걷다 보면 보인다
        let mut chips = pick(land, seed ^ 51, 4, 60.0, &[], |l, p| {
            l.at(p) == FOREST && (3.0..25.0).contains(&l.path_dist(p)) && p.dist(house) > 25.0
        });
        if chips.len() < 4 {
            chips.extend(pick(land, seed ^ 52, 4 - chips.len(), 40.0, &chips, |l, p| l.at(p) == FOREST));
        }
        // 너구리: 물가 가까이, 없으면 집 둘레
        let dogs = pick(land, seed ^ 61, 2, 120.0, &[], |l, p| {
            l.near(p, FRESH) && (20.0..250.0).contains(&p.dist(house))
        });
        for (i, a) in all.iter_mut().enumerate() {
            let home = match SMALL[i] {
                5 => chips.get(i).copied().unwrap_or(house.add(30.0 + i as f32 * 6.0, 30.0)),
                6 => dogs.get(i - 4).copied().unwrap_or(house.add(if i == 4 { -34.0 } else { 38.0 }, 26.0)),
                // 고양이: 오두막(가로 16, 세로 15 m 안) 앞 양옆
                _ => house.add(if i == 6 { 4.6 } else { -5.2 }, if i == 6 { 5.0 } else { 4.2 }),
            };
            let den = match SMALL[i] {
                5 => home.add(unit(seed ^ i as u64) * 6.0 - 3.0, 3.0),
                6 => home.add(10.0, -8.0),
                _ => home,
            };
            let den = if land.walkable(den) { den } else { home };
            *a = Little {
                one: One { at: home, goal: home, clip: IDLE, yaw: unit(seed ^ 70 ^ i as u64) * std::f32::consts::TAU, ..One::default() },
                hidden: false,
                den,
                home,
            };
        }
        Littles { seed, all, time: 0.0, minute: i64::MIN, count: 0, last: None, pace: 0.0 }
    }

    fn roll(&mut self, i: usize) -> f32 {
        self.count += 1;
        unit(self.seed ^ 0x5A11 ^ (i as u64) << 48 ^ self.count)
    }

    fn place(&mut self, minute: i64) {
        for (i, a) in self.all.iter_mut().enumerate() {
            let sleeps = match SMALL[i] {
                5 => !chip_day(minute),
                6 => !dog_night(minute),
                _ => false,
            };
            a.one.at = if sleeps { a.den } else { a.home };
            a.one.goal = a.one.at;
            a.one.go = 0.0;
            a.one.mode = CALM;
            a.one.until = 0.0;
            a.one.clip = if sleeps || SMALL[i] == 7 { SLEEP } else { IDLE };
            a.hidden = SMALL[i] == 5 && sleeps;
        }
    }

    pub fn step(&mut self, land: &Land, dt: f32, player: P, minute: i64) {
        if self.minute == i64::MIN || (minute - self.minute).abs() > 10 {
            self.place(minute);
            self.last = None;
        }
        self.minute = minute;
        self.time += dt;
        if dt > 0.0 {
            let moved = self.last.map_or(0.0, |q| q.dist(player) / dt);
            // 옮겨 놓은 것(순간이동)은 걸음으로 치지 않는다
            let moved = if moved > 12.0 { 0.0 } else { moved };
            self.pace += (moved - self.pace) * (dt * 6.0).min(1.0);
        }
        self.last = Some(player);
        for (i, kind) in SMALL.iter().enumerate() {
            match kind {
                5 => self.chipmunk(land, i, dt, player, minute),
                6 => self.raccoon(land, i, dt, player, minute),
                _ => self.cat(land, i, dt, player),
            }
        }
    }

    fn chipmunk(&mut self, land: &Land, i: usize, dt: f32, player: P, minute: i64) {
        let mut a = self.all[i];
        let d = a.one.at.dist(player);
        let day = chip_day(minute);
        if a.hidden {
            // 틈에서는 사람이 멀어진 뒤 나온다
            if day && a.den.dist(player) > 10.0 && self.time >= a.one.until {
                a.hidden = false;
                a.one.mode = CALM;
                a.one.clip = ALERT;
                a.one.until = self.time + 2.0;
            }
        } else if (d < CHIP_SCARE || !day) && a.one.mode != FLEE {
            a.one.mode = FLEE;
            a.one.goal = a.den;
            a.one.go = if day { 2.6 } else { 0.8 };
        }
        if !a.hidden {
            if a.one.mode == FLEE {
                if a.one.at.dist(a.den) < 0.3 {
                    a.hidden = true;
                    a.one.go = 0.0;
                    a.one.until = self.time + 5.0;
                }
            } else if a.one.go > 0.0 {
                if a.one.at.dist(a.one.goal) < 0.2 {
                    a.one.go = 0.0;
                    a.one.until = self.time;
                }
            } else if self.time >= a.one.until {
                let r = self.roll(i);
                if r < 0.45 {
                    a.one.clip = EAT;
                    a.one.until = self.time + 3.0 + self.roll(i) * 6.0;
                } else if r < 0.6 {
                    a.one.clip = ALERT;
                    a.one.until = self.time + 1.0 + self.roll(i) * 2.0;
                } else {
                    let an = self.roll(i) * std::f32::consts::TAU;
                    let far = 1.0 + self.roll(i) * 4.0;
                    let p = a.home.add(an.cos() * far, an.sin() * far);
                    if land.walkable(p) {
                        a.one.goal = p;
                        a.one.go = 1.4;
                    }
                }
            }
            travel(land, &mut a.one, dt, false);
        }
        if a.hidden {
            a.one.speed = 0.0;
        }
        self.all[i] = a;
    }

    fn raccoon(&mut self, land: &Land, i: usize, dt: f32, player: P, minute: i64) {
        let mut a = self.all[i];
        let d = a.one.at.dist(player);
        let night = dog_night(minute);
        if d < DOG_FLEE && a.one.mode != FLEE {
            let away = yaw_to(player, a.one.at);
            let (fx, fz) = forward(away);
            let p = a.one.at.add(fx * 18.0, fz * 18.0);
            a.one.goal = if land.walkable(p) { p } else { a.den };
            a.one.go = 2.6;
            a.one.mode = FLEE;
        } else if d < DOG_FREEZE && a.one.mode == CALM {
            a.one.go = 0.0;
            a.one.clip = ALERT;
            a.one.yaw = yaw_to(a.one.at, player);
            a.one.until = self.time + 1.5;
        }
        match a.one.mode {
            FLEE => {
                if a.one.at.dist(a.one.goal) < 0.6 || a.one.go <= 0.0 {
                    a.one.mode = LOOK_BACK;
                    a.one.go = 0.0;
                    a.one.clip = ALERT;
                    a.one.yaw = yaw_to(a.one.at, player);
                    a.one.until = self.time + 3.0;
                }
            }
            LOOK_BACK => {
                if self.time >= a.one.until {
                    a.one.mode = CALM;
                }
            }
            _ => {
                let base = if night { a.home } else { a.den };
                if a.one.go > 0.0 {
                    if a.one.at.dist(a.one.goal) < 0.4 {
                        a.one.go = 0.0;
                        a.one.until = self.time;
                    }
                } else if self.time >= a.one.until {
                    if a.one.at.dist(base) > 10.0 {
                        a.one.goal = base;
                        a.one.go = 0.7;
                    } else if !night {
                        a.one.clip = SLEEP;
                        a.one.until = self.time + 20.0;
                    } else if self.roll(i) < 0.5 {
                        a.one.clip = EAT;
                        a.one.until = self.time + 5.0 + self.roll(i) * 12.0;
                    } else {
                        let an = self.roll(i) * std::f32::consts::TAU;
                        let far = 2.0 + self.roll(i) * 6.0;
                        let p = base.add(an.cos() * far, an.sin() * far);
                        if land.walkable(p) {
                            a.one.goal = p;
                            a.one.go = 0.5;
                        }
                    }
                }
            }
        }
        travel(land, &mut a.one, dt, false);
        self.all[i] = a;
    }

    /// 집 둘레에서 존다. 다가가면 고개를 들고, 빠르게 다가가면 비킨다. 조용해지면 제자리로 걸어 돌아온다
    fn cat(&mut self, land: &Land, i: usize, dt: f32, player: P) {
        let mut a = self.all[i];
        let d = a.one.at.dist(player);
        if d < CAT_LOOK + 1.0 && self.pace > 2.5 && a.one.mode != FLEE {
            let (fx, fz) = forward(yaw_to(player, a.one.at));
            let p = a.one.at.add(fx * 4.0, fz * 4.0);
            if land.walkable(p) {
                a.one.goal = p;
                a.one.go = 2.4;
                a.one.mode = FLEE;
            }
        }
        if a.one.mode == FLEE {
            if a.one.at.dist(a.one.goal) < 0.4 || a.one.go <= 0.0 {
                a.one.mode = CALM;
                a.one.go = 0.0;
                a.one.clip = ALERT;
                a.one.until = self.time + 8.0;
            }
        } else if a.one.go > 0.0 {
            if a.one.at.dist(a.one.goal) < 0.3 {
                a.one.go = 0.0;
                a.one.until = self.time;
            }
        } else if d < CAT_LOOK {
            a.one.clip = ALERT;
            a.one.yaw = yaw_to(a.one.at, player);
            a.one.until = self.time + 3.0;
        } else if self.time >= a.one.until {
            if a.one.at.dist(a.home) > 0.6 {
                a.one.goal = a.home;
                a.one.go = 0.6;
            } else if self.roll(i) < 0.75 {
                a.one.clip = SLEEP;
                a.one.until = self.time + 30.0 + self.roll(i) * 40.0;
            } else {
                a.one.clip = IDLE;
                a.one.until = self.time + 6.0;
            }
        }
        travel(land, &mut a.one, dt, false);
        self.all[i] = a;
    }

    /// 여덟 × [x, z, yaw, 동작, 빠르기, 종, 보임]
    pub fn rows(&self) -> Vec<f32> {
        let mut out = Vec::with_capacity(8 * 7);
        for (i, a) in self.all.iter().enumerate() {
            out.extend([a.one.at.x, a.one.at.z, a.one.yaw, a.one.clip as f32, a.one.speed, SMALL[i] as f32, if a.hidden { 0.0 } else { 1.0 }]);
        }
        out
    }
}

/// 모델 앞은 yaw 0 에서 -Z
fn yaw_to(from: P, to: P) -> f32 {
    (from.x - to.x).atan2(from.z - to.z)
}

fn forward(yaw: f32) -> (f32, f32) {
    (-yaw.sin(), -yaw.cos())
}

/// 목표로 몸을 돌리며 나아간다. 물과 바다로는 들어가지 않는다
fn travel(land: &Land, a: &mut One, dt: f32, boar: bool) {
    if a.go <= 0.0 {
        a.speed = 0.0;
        if a.clip == WALK || a.clip == RUN {
            a.clip = IDLE;
        }
        return;
    }
    let want = yaw_to(a.at, a.goal);
    let turn = (want - a.yaw + std::f32::consts::PI).rem_euclid(std::f32::consts::TAU) - std::f32::consts::PI;
    let rate = if a.go > 2.0 { 6.0 } else { 2.5 } * dt;
    a.yaw += turn.clamp(-rate, rate);
    // 크게 돌 때는 천천히(옆으로 미끄러지지 않게)
    let v = a.go * (1.0 - turn.abs() / 2.0).clamp(0.15, 1.0);
    let (fx, fz) = forward(a.yaw);
    let step = (v * dt).min(a.at.dist(a.goal));
    let next = a.at.add(fx * step, fz * step);
    if !land.walkable(next) && land.walkable(a.at) {
        a.go = 0.0;
        a.speed = 0.0;
        a.clip = IDLE;
        return;
    }
    a.at = next;
    a.speed = v;
    a.clip = if v > if boar { 2.0 } else { 2.2 } { RUN } else { WALK };
}

/// 흔적: 멧돼지 먹는 곳에 가까운 길 옆 1~3 m 에 파헤친 흙(0), 진흙 밑동(1), 발자국(2). 고라니 자리에 누운 자국(3)과 똥(4)
fn traces(land: &Land, seed: u64, boar: P, feed: [P; 5]) -> Vec<(u8, P, f32, f32)> {
    let mut out = Vec::new();
    let mut near: Vec<P> = land.paths.iter().copied().filter(|p| p.dist(boar) < 110.0).collect();
    near.sort_by(|a, b| a.dist(boar).total_cmp(&b.dist(boar)));
    let mut used: Vec<P> = Vec::new();
    for (n, p) in near.iter().enumerate() {
        if used.len() >= 6 {
            break;
        }
        if used.iter().any(|q| q.dist(*p) < 9.0) {
            continue;
        }
        let r = |k: u64| unit(seed ^ 0x77 ^ (n as u64) << 16 ^ k);
        // 길에서 멧돼지 쪽으로 1~3 m
        let d = p.dist(boar).max(1.0);
        let off = 1.2 + r(1) * 1.8;
        let spot = p.add((boar.x - p.x) / d * off, (boar.z - p.z) / d * off);
        if !land.walkable(spot) || land.path_dist(spot) < 0.9 {
            continue;
        }
        used.push(*p);
        let yaw = r(2) * std::f32::consts::TAU;
        match used.len() % 3 {
            1 => out.push((0, spot, yaw, 0.8 + r(3) * 1.2)),
            2 => out.push((1, spot, yaw, 1.0)),
            _ => {
                for k in 0..7 {
                    let s = k as f32 * 0.38;
                    let side = if k % 2 == 0 { 0.09 } else { -0.09 };
                    let q = spot.add(yaw.sin() * s + yaw.cos() * side, yaw.cos() * s - yaw.sin() * side);
                    out.push((2, q, yaw, 1.0));
                }
            }
        }
    }
    for (g, f) in feed.iter().take(4).enumerate() {
        let r = |k: u64| unit(seed ^ 0x99 ^ (g as u64) << 16 ^ k);
        out.push((3, f.add(r(1) * 8.0 - 4.0, r(2) * 8.0 - 4.0), r(3) * 6.0, 1.0));
        out.push((4, f.add(r(4) * 10.0 - 5.0, r(5) * 10.0 - 5.0), r(6) * 6.0, 1.0));
    }
    out.retain(|t| land.walkable(t.1));
    out
}

#[derive(GodotClass)]
#[class(init, base=RefCounted)]
struct BionBeasts {
    herd: Option<Herd>,
    otters: Option<crate::otter::Pair>,
    upo_birds: Option<crate::upo::Flock>,
}

#[godot_api]
impl BionBeasts {
    /// {seed, biome: PackedByteArray(128x128), paths: PackedVector2Array, home: Vector2}
    #[func]
    fn configure(&mut self, d: VarDictionary) -> bool {
        let seed = d.get("seed").and_then(|v| v.try_to::<i64>().ok()).unwrap_or(0);
        let biome = d.get("biome").and_then(|v| v.try_to::<PackedByteArray>().ok());
        let paths = d.get("paths").and_then(|v| v.try_to::<PackedVector2Array>().ok());
        let home = d.get("home").and_then(|v| v.try_to::<Vector2>().ok()).unwrap_or(Vector2::ZERO);
        let (Some(biome), Some(paths)) = (biome, paths) else {
            return false;
        };
        self.herd = Herd::new(
            seed as u64,
            biome.to_vec(),
            paths.as_slice().iter().map(|v| P { x: v.x, z: v.y }).collect(),
            P { x: home.x, z: home.y },
        );
        self.herd.is_some()
    }

    /// 우포의 수달. 덮개·높이(513x513), 물낯(128x128, 물 아닌 칸은 NaN). 물가가 없으면 false
    #[func]
    fn configure_otter(&mut self, cover: PackedByteArray, heights: PackedFloat32Array, surface: PackedFloat32Array, seed: i64, near: Vector2) -> bool {
        self.otters = crate::otter::Pair::new(cover.to_vec(), heights.to_vec(), surface.to_vec(), seed as u64, (near.x, near.y));
        self.otters.is_some()
    }

    #[func]
    fn configure_upo_birds(&mut self, cover: PackedByteArray, heights: PackedFloat32Array, surface: PackedFloat32Array, seed: i64, near: Vector2) -> bool {
        self.upo_birds = crate::upo::Flock::new(cover.to_vec(), heights.to_vec(), surface.to_vec(), seed as u64, (near.x, near.y));
        self.upo_birds.is_some()
    }

    #[func]
    fn step_upo_birds(&mut self, dt: f64, player: Vector3, sneaking: bool) {
        if let Some(f) = &mut self.upo_birds {
            f.step(dt.clamp(0.0, 0.1) as f32, (player.x, player.z), sneaking);
        }
    }

    /// 따오기가 오는 때
    #[func]
    fn set_upo_clock(&mut self, day: i64, minute: i64) {
        if let Some(f) = &mut self.upo_birds {
            f.set_clock(day, minute);
        }
    }

    /// 종(0~11) 하나의 MultiMesh 버퍼, 100 은 새의 물결, 101 은 물고기가 튄 물결
    #[func]
    fn upo_buffer(&self, kind: i64) -> PackedFloat32Array {
        let Some(f) = &self.upo_birds else {
            return PackedFloat32Array::new();
        };
        let rows = match kind {
            100 => f.wakes(),
            101 => f.splashes(),
            _ => f.buffer(kind.max(0) as usize),
        };
        PackedFloat32Array::from(rows.as_slice())
    }

    /// 두 마리 × [x, z, y, yaw, 동작, 빠르기, 보임, 젖음]
    #[func]
    fn step_otter(&mut self, dt: f64, player: Vector3, minute: i64) -> PackedFloat32Array {
        let Some(o) = &mut self.otters else {
            return PackedFloat32Array::new();
        };
        PackedFloat32Array::from(o.step(dt.clamp(0.0, 0.1) as f32, (player.x, player.z), minute).as_slice())
    }

    /// 똥 자리 × [x, z, y, 씨앗]
    #[func]
    fn otter_traces(&self) -> PackedFloat32Array {
        self.otters.as_ref().map_or_else(PackedFloat32Array::new, |o| PackedFloat32Array::from(o.traces().as_slice()))
    }

    /// 여덟 마리 × [x, z, yaw, 동작, 빠르기, 종]
    #[func]
    fn step(&mut self, dt: f64, player: Vector3, minute: i64) -> PackedFloat32Array {
        let Some(h) = &mut self.herd else {
            return PackedFloat32Array::new();
        };
        h.step(dt.clamp(0.0, 0.1) as f32, P { x: player.x, z: player.z }, minute);
        PackedFloat32Array::from(h.rows().as_slice())
    }

    /// 작은 짐승 여덟 × [x, z, yaw, 동작, 빠르기, 종, 보임]
    #[func]
    fn step_small(&mut self, dt: f64, player: Vector3, minute: i64) -> PackedFloat32Array {
        let Some(h) = &mut self.herd else {
            return PackedFloat32Array::new();
        };
        let rows = h.step_small(dt.clamp(0.0, 0.1) as f32, P { x: player.x, z: player.z }, minute);
        PackedFloat32Array::from(rows.as_slice())
    }

    /// 흔적 × [종류, x, z, yaw, 크기]
    #[func]
    fn traces(&self) -> PackedFloat32Array {
        let Some(h) = &self.herd else {
            return PackedFloat32Array::new();
        };
        let v: Vec<f32> = h
            .traces
            .iter()
            .flat_map(|t| [t.0 as f32, t.1.x, t.1.z, t.2, t.3])
            .collect();
        PackedFloat32Array::from(v.as_slice())
    }

    /// 다섯 무리 × [먹이 x, z, 잠자리 x, z]
    #[func]
    fn sites(&self) -> PackedFloat32Array {
        let Some(h) = &self.herd else {
            return PackedFloat32Array::new();
        };
        let v: Vec<f32> = (0..5)
            .flat_map(|g| [h.feed[g].x, h.feed[g].z, h.bed[g].x, h.bed[g].z])
            .collect();
        PackedFloat32Array::from(v.as_slice())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// 가운데 섬: 서쪽은 숲, 동쪽은 풀밭, 남북으로 길 하나
    fn island() -> Herd {
        let mut b = vec![SEA; (SIZE * SIZE) as usize];
        for z in 20..108 {
            for x in 20..108 {
                b[(z * SIZE + x) as usize] = if x < 64 { FOREST } else { MEADOW };
            }
        }
        let paths = (-80..80).map(|k| P { x: 40.0, z: k as f32 * 8.0 }).collect();
        Herd::new(7, b, paths, P { x: 40.0, z: 0.0 }).expect("자리가 있어야 한다")
    }

    #[test]
    fn eight_beasts_on_land_at_any_hour() {
        let mut h = island();
        for hour in 0..24 {
            h.step(0.1, P { x: 900.0, z: 900.0 }, hour * 60);
            assert_eq!(h.rows().len(), 48);
            assert!(h.one.iter().all(|a| h.land.walkable(a.at)));
        }
        assert!(h.land.path_dist(h.bed[4]) > 60.0);
    }

    #[test]
    fn deer_freeze_then_flee_and_nothing_jumps() {
        let mut h = island();
        h.step(0.1, P { x: 900.0, z: 900.0 }, 1100);
        let at = h.one[0].at;
        h.step(0.1, at.add(30.0, 0.0), 1100);
        assert_eq!(h.one[0].clip, ALERT);
        let from = at.add(15.0, 0.0);
        let mut last = h.one;
        for _ in 0..80 {
            h.step(0.1, from, 1100);
            for (a, b) in h.one.iter().zip(last) {
                assert!(a.at.dist(b.at) < 0.7, "순간이동");
            }
            last = h.one;
        }
        assert!(h.one[0].at.dist(from) > 30.0);
    }

    #[test]
    fn boar_leaves_and_never_approaches() {
        let mut h = island();
        h.step(0.1, P { x: 900.0, z: 900.0 }, 1140);
        let from = h.one[5].at.add(20.0, 0.0);
        for _ in 0..200 {
            h.step(0.1, from, 1140);
        }
        assert!(h.one[5].at.dist(from) > 35.0);
    }

    #[test]
    fn small_ones_hide_watch_and_step_aside() {
        let mut h = island();
        let far = P { x: 900.0, z: 900.0 };
        h.step_small(0.1, far, 720);
        assert!((0..4).all(|i| !h.little.all[i].hidden));
        // 다람쥐는 다가가면 틈에 숨는다
        let from = h.little.all[0].one.at.add(4.0, 0.0);
        for _ in 0..120 {
            h.step_small(0.1, from, 720);
        }
        assert!(h.little.all[0].hidden);
        // 고양이는 천천히 가면 고개만 들고, 빠르게 가면 비킨다
        let cat = h.little.all[6].one.at;
        h.step_small(0.1, cat.add(3.0, 0.0), 720);
        assert_eq!(h.little.all[6].one.clip, ALERT);
        assert!(h.little.all[6].one.at.dist(cat) < 0.1);
        let mut x = 12.0;
        while x > 2.0 {
            x -= 0.45;
            h.step_small(0.1, cat.add(x, 0.0), 721);
        }
        for _ in 0..30 {
            h.step_small(0.1, cat.add(2.0, 0.0), 721);
        }
        assert!(h.little.all[6].one.at.dist(cat) > 2.0, "비키지 않음");
        // 너구리는 낮에는 자고 밤에는 깨어 있다
        h.step_small(0.1, far, 720);
        h.step_small(0.1, far, 1380);
        assert!(h.little.all[4].one.clip != SLEEP);
        assert!(h.little.all.iter().all(|a| h.land.walkable(a.one.at)));
    }

    #[test]
    fn traces_sit_beside_the_path() {
        let h = island();
        let dig: Vec<_> = h.traces.iter().filter(|t| t.0 < 2).collect();
        assert!(!dig.is_empty());
        assert!(dig.iter().all(|t| h.land.path_dist(t.1) < 5.0));
    }
}
