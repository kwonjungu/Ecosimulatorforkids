//! u6b 우포의 수달 한 쌍. 새벽과 해 질 녘에만 물가를 돌고, 사람이 20 m 안에 오면 물속으로 숨는다.
//! 물에서 12 m 넘게 뭍으로 들어가지 않는다. 자리는 씨앗으로 정하고 저장하지 않는다.
use crate::region::Land;

const IDLE: f32 = 0.0;
const WALK: f32 = 1.0;
const EAT: f32 = 3.0;
const ALERT: f32 = 4.0;
const SWIM: f32 = 6.0;
pub const INLAND: f32 = 12.0;
const HIDE_M: f32 = 20.0;
const BACK_M: f32 = 35.0;
const SWIM_MPS: f32 = 0.9;
const WALK_MPS: f32 = 0.6;

type At = (f32, f32);

fn dist(a: At, b: At) -> f32 {
    ((a.0 - b.0).powi(2) + (a.1 - b.1).powi(2)).sqrt()
}

fn mix(a: u64) -> u64 {
    let mut h = a.wrapping_add(0x9E37_79B9_7F4A_7C15);
    h = (h ^ (h >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
    h = (h ^ (h >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
    h ^ (h >> 31)
}

pub fn active(minute: i64) -> bool {
    let m = minute.rem_euclid(1440);
    (300..450).contains(&m) || (1020..1170).contains(&m)
}

pub struct Pair {
    cover: Vec<u8>,
    heights: Vec<f32>,
    surface: Vec<f32>,
    pub route: Vec<At>,
    /// 길목마다 올라갈 수 있는 뭍(없으면 None)
    pub shore: Vec<Option<At>>,
    seed: u64,
    next: usize,
    at: At,
    yaw: f32,
    /// 0 헤엄, 1 뭍으로, 2 뭍에서 쉬기, 3 물로
    mode: u8,
    rest: f32,
    doing: f32,
    wet: f32,
    trail: Vec<(At, f32, f32)>,
    hidden: bool,
    turns: u64,
}

impl Pair {
    fn land(&self) -> Land<'_> {
        Land { cover: &self.cover, heights: &self.heights, surface: &self.surface }
    }

    fn depth(&self, p: At) -> f32 {
        self.land().depth(p.0, p.1)
    }

    pub fn near_water(&self, p: At) -> bool {
        if self.depth(p) > 0.0 {
            return true;
        }
        [3.0, 6.0, 9.0, INLAND].iter().any(|&r| (0..12).any(|k| {
            let a = k as f32 * std::f32::consts::TAU / 12.0;
            self.depth((p.0 + a.cos() * r, p.1 + a.sin() * r)) > 0.0
        }))
    }

    fn clear(&self, a: At, b: At) -> bool {
        let n = (dist(a, b) / 3.0).ceil().max(1.0) as usize;
        (0..=n).all(|i| {
            let t = i as f32 / n as f32;
            self.depth((a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t)) > 0.15
        })
    }

    /// near 둘레 900 m 에서 뭍이 가까운 얕은 물을 찾아 길을 잇는다. 물이 없으면 None
    pub fn new(cover: Vec<u8>, heights: Vec<f32>, surface: Vec<f32>, seed: u64, near: At) -> Option<Self> {
        if cover.len() != 513 * 513 || heights.len() != 513 * 513 || surface.len() != 128 * 128 {
            return None;
        }
        let mut s = Pair { cover, heights, surface, route: Vec::new(), shore: Vec::new(), seed, next: 1, at: near, yaw: 0.0, mode: 0, rest: 0.0, doing: IDLE, wet: 30.0, trail: Vec::new(), hidden: true, turns: 0 };
        let mut wet: Vec<(At, Option<At>)> = Vec::new();
        let mut z = near.1 - 900.0;
        while z <= near.1 + 900.0 {
            let mut x = near.0 - 900.0;
            while x <= near.0 + 900.0 {
                let p = (x, z);
                let d = s.depth(p);
                if (0.3..2.5).contains(&d) {
                    // 16 m 안에 뭍이 있는 물
                    let beach = (1..=4).flat_map(|r| (0..8).map(move |k| (r as f32 * 4.0, k as f32 * std::f32::consts::FRAC_PI_4)))
                        .map(|(r, a)| (x + a.cos() * r, z + a.sin() * r))
                        .find(|&q| s.depth(q) == 0.0 && s.land().level(q.0, q.1).is_finite() && s.land().height(q.0, q.1) - s.land().level(q.0, q.1) < 0.8);
                    if beach.is_some() {
                        wet.push((p, beach));
                    }
                }
                x += 12.0;
            }
            z += 12.0;
        }
        let start = wet.iter().copied().min_by(|a, b| (dist(a.0, near) - 60.0).abs().total_cmp(&(dist(b.0, near) - 60.0).abs()))?;
        let mut route = vec![start];
        while route.len() < 10 {
            let last = route[route.len() - 1].0;
            let pick = wet.iter().copied()
                .filter(|w| route.iter().all(|r| dist(r.0, w.0) >= 24.0) && dist(last, w.0) < 70.0 && dist(start.0, w.0) < 260.0 && s.clear(last, w.0))
                .min_by(|a, b| dist(last, a.0).total_cmp(&dist(last, b.0)));
            let Some(p) = pick else { break };
            route.push(p);
        }
        if route.len() < 2 {
            return None;
        }
        s.route = route.iter().map(|r| r.0).collect();
        s.shore = route.iter().map(|r| r.1.filter(|&q| s.clear_to_shore(r.0, q))).collect();
        s.at = s.route[0];
        Some(s)
    }

    fn clear_to_shore(&self, from: At, to: At) -> bool {
        (0..=8).all(|i| {
            let t = i as f32 / 8.0;
            self.near_water((from.0 + (to.0 - from.0) * t, from.1 + (to.1 - from.1) * t))
        })
    }

    /// 길은 가던 만큼 갔다가 되돌아온다(곧은 물길만 이었으므로 거꾸로도 물이다)
    fn index(&self, turn: u64) -> usize {
        let n = self.route.len() as u64;
        let k = turn % (2 * n - 2);
        (if k < n { k } else { 2 * n - 2 - k }) as usize
    }

    fn walk_to(&mut self, to: At, pace: f32, dt: f32) -> bool {
        let d = dist(self.at, to);
        if d < 0.15 {
            return true;
        }
        let step = (pace * dt).min(d);
        let (dx, dz) = ((to.0 - self.at.0) / d, (to.1 - self.at.1) / d);
        self.at = (self.at.0 + dx * step, self.at.1 + dz * step);
        self.yaw = (-dx).atan2(-dz);
        false
    }

    fn surface_away_from(&mut self, player: At) {
        // 사람에게서 BACK_M 넘게 떨어진 길목 가운데 가장 가까운 곳에서 다시 떠오른다
        let found = (0..self.route.len()).filter(|&i| dist(self.route[i], player) > BACK_M)
            .min_by(|&a, &b| dist(self.route[a], player).total_cmp(&dist(self.route[b], player)));
        if let Some(i) = found {
            self.at = self.route[i];
            self.turns = i as u64;
            self.next = self.index(self.turns + 1);
            self.mode = 0;
            self.wet = 30.0;
            self.trail.clear();
            self.hidden = false;
        }
    }

    /// 두 마리 × [x, z, y, yaw, 동작, 빠르기, 보임, 젖음]
    pub fn step(&mut self, dt: f32, player: At, minute: i64) -> Vec<f32> {
        if !active(minute) {
            self.hidden = true;
        } else if self.hidden {
            self.surface_away_from(player);
        } else if dist(self.at, player) < HIDE_M || self.trail.last().is_some_and(|t| dist(t.0, player) < HIDE_M) {
            self.hidden = true;
        }
        let mut clip = SWIM;
        let mut speed = 0.0;
        if !self.hidden {
            self.wet = (self.wet - dt).max(0.0);
            match self.mode {
                0 => {
                    self.wet = 30.0;
                    speed = SWIM_MPS;
                    if self.walk_to(self.route[self.next], SWIM_MPS, dt) {
                        let here = self.next;
                        self.turns += 1;
                        self.next = self.index(self.turns + 1);
                        if self.shore[here].is_some() && mix(self.seed ^ self.turns) % 3 == 0 {
                            self.mode = 1;
                            self.next = here;
                        }
                    }
                }
                1 => {
                    let land = self.shore[self.next].unwrap_or(self.route[self.next]);
                    speed = WALK_MPS;
                    clip = if self.depth(self.at) > 0.15 { SWIM } else { WALK };
                    if self.walk_to(land, WALK_MPS, dt) {
                        let r = mix(self.seed ^ self.turns ^ 0x51);
                        self.mode = 2;
                        self.rest = 8.0 + (r % 14) as f32;
                        self.doing = [IDLE, ALERT, EAT, EAT][(r >> 8) as usize % 4];
                    }
                }
                2 => {
                    clip = self.doing;
                    self.rest -= dt;
                    if self.rest <= 0.0 {
                        self.mode = 3;
                    }
                }
                _ => {
                    speed = WALK_MPS;
                    clip = if self.depth(self.at) > 0.15 { SWIM } else { WALK };
                    if self.walk_to(self.route[self.next], WALK_MPS, dt) {
                        self.mode = 0;
                        self.next = self.index(self.turns + 1);
                    }
                }
            }
            if self.trail.last().is_none_or(|t| dist(t.0, self.at) > 0.25) {
                self.trail.push((self.at, self.yaw, clip));
                if self.trail.len() > 10 {
                    self.trail.remove(0);
                }
            }
        }
        // 둘째는 첫째가 지난 자리를 2.5 m 뒤에서 따른다
        let second = self.trail.first().copied().unwrap_or((self.at, self.yaw, clip));
        let mut out = Vec::with_capacity(16);
        for (at, yaw, mut what, shown) in [(self.at, self.yaw, clip, !self.hidden), (second.0, second.1, second.2, !self.hidden && self.trail.len() == 10)] {
            let moving = speed > 0.0;
            if !moving && dist(at, self.at) > 0.01 {
                what = if self.depth(at) > 0.15 { SWIM } else { IDLE };
            }
            let deep = self.depth(at);
            let y = if what == SWIM && deep > 0.1 { self.land().level(at.0, at.1) - 0.15 } else { self.land().height(at.0, at.1) };
            out.extend_from_slice(&[at.0, at.1, y, yaw, what, speed, if shown { 1.0 } else { 0.0 }, if self.wet > 0.0 { 1.0 } else { 0.0 }]);
        }
        out
    }

    /// 흔적 × [x, z, y, 씨앗]: 길목의 뭍 돌 위에 남긴 똥 자리
    pub fn traces(&self) -> Vec<f32> {
        self.shore.iter().enumerate().filter_map(|(i, s)| s.map(|p| (i, p))).take(4)
            .flat_map(|(i, p)| [p.0, p.1, self.land().height(p.0, p.1), (mix(self.seed ^ i as u64) % 1000) as f32])
            .collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// 서쪽 절반은 물낯 10, 바닥 9.2 / 동쪽은 뭍 10.3
    fn lake() -> Pair {
        let heights: Vec<f32> = (0..513 * 513).map(|k| if k % 513 < 256 { 9.2 } else { 10.3 }).collect();
        let surface: Vec<f32> = (0..128 * 128).map(|k| if k % 128 < 64 { 10.0 } else { f32::NAN }).collect();
        Pair::new(vec![0; 513 * 513], heights, surface, 7, (10.0, 0.0)).expect("물가가 있다")
    }

    #[test]
    fn dawn_and_dusk_only_and_never_far_inland() {
        let mut p = lake();
        let far = (700.0, 700.0);
        assert!(p.step(0.1, far, 720)[6] == 0.0, "낮");
        let mut seen = 0;
        for _ in 0..12000 {
            let r = p.step(0.1, far, 360);
            for o in r.chunks(8).filter(|o| o[6] > 0.5) {
                assert!(p.near_water((o[0], o[1])), "뭍 깊숙이 {} {}", o[0], o[1]);
                seen += 1;
            }
        }
        assert!(seen > 10000);
        assert!(!p.traces().is_empty());
    }

    #[test]
    fn hides_from_a_person() {
        let mut p = lake();
        let r = p.step(0.1, (700.0, 700.0), 1080);
        assert!(r[6] == 1.0);
        let r = p.step(0.1, (r[0] + 10.0, r[1]), 1080);
        assert!(r[6] == 0.0 && r[14] == 0.0);
    }

    #[test]
    fn no_water_no_otters() {
        assert!(Pair::new(vec![0; 513 * 513], vec![5.0; 513 * 513], vec![f32::NAN; 128 * 128], 1, (0.0, 0.0)).is_none());
    }
}
