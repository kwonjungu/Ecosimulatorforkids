//! 알아챔과 달아나기. ecology/wander.gd 의 _notice, _hidden, _escape_target 과 같다.
use crate::core::{clampf, maxf, minf, Ground, Loco, V2};
use crate::{dfloat, dvec, num, Keys};
use godot::prelude::*;

/// 주인공이 내는 자극 (ecology/senses.gd)
pub struct Sense {
    pub at: V2,
    vel: V2,
    speed: f64,
    noise: f64,
    sight: f64,
    still: f64,
    /// 바람이 부는 쪽과 빠르기(m/s)
    wind: V2,
}

impl Sense {
    pub(crate) fn read(d: &VarDictionary, at: V2) -> Sense {
        let key = |t: &str| GString::from(t).to_variant();
        Sense {
            at,
            vel: dvec(d, &key("vel")).unwrap_or(V2::ZERO),
            speed: dfloat(d, &key("speed"), 0.0),
            noise: dfloat(d, &key("noise"), 0.0),
            sight: dfloat(d, &key("sight"), 2.0),
            still: dfloat(d, &key("still"), 0.0),
            wind: dvec(d, &key("wind")).unwrap_or(V2::ZERO),
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Mode {
    Calm,
    Ear,
    Look,
    Back,
    Flee,
}

impl Mode {
    pub fn name(self) -> &'static str {
        match self {
            Mode::Calm => "",
            Mode::Ear => "ear",
            Mode::Look => "look",
            Mode::Back => "back",
            Mode::Flee => "flee",
        }
    }
}

#[derive(Clone, Copy)]
pub struct Mind {
    pub alert: f64,
    x: f64,
    y: f64,
    age: f64,
    flee_left: f64,
    detour: i64,
    block: f64,
}

impl Mind {
    pub fn new(pos: V2) -> Mind {
        Mind { alert: 0.0, x: f64::from(pos.x), y: f64::from(pos.y), age: 99.0, flee_left: 0.0, detour: 0, block: 0.0 }
    }

    pub(crate) fn import(d: &VarDictionary, k: &Keys) -> Option<Mind> {
        let f = |key: &Variant| d.get(key).and_then(|v| num(&v));
        Some(Mind {
            alert: f(&k.alert)?,
            x: f(&k.mind_x).unwrap_or(0.0),
            y: f(&k.mind_y).unwrap_or(0.0),
            age: f(&k.mind_age).unwrap_or(99.0),
            flee_left: f(&k.flee_left).unwrap_or(0.0),
            detour: f(&k.detour).unwrap_or(0.0) as i64,
            block: f(&k.block_time).unwrap_or(0.0),
        })
    }

    pub(crate) fn export(&self, d: &mut VarDictionary, k: &Keys) {
        d.set(&k.alert, &self.alert.to_variant());
        d.set(&k.mind_x, &self.x.to_variant());
        d.set(&k.mind_y, &self.y.to_variant());
        d.set(&k.mind_age, &self.age.to_variant());
        d.set(&k.flee_left, &self.flee_left.to_variant());
        d.set(&k.detour, &self.detour.to_variant());
        d.set(&k.block_time, &self.block.to_variant());
    }

    pub fn at(&self) -> V2 {
        V2::of(self.x, self.y)
    }

    pub fn notice(&mut self, ground: &mut Ground, pos: V2, dt: f64, sense: &Sense, shy: Option<[f64; 3]>, nose: f64) -> Mode {
        let at = sense.at;
        let speed = sense.speed;
        let away = pos.dist(at);
        // 가만히 있으면 절반, 달리면 두 배 거리에서 알아챈다
        let k = if speed > 4.0 {
            2.0
        } else if speed < 0.3 {
            0.5
        } else {
            1.0
        };
        let reach = shy.map_or_else(|| maxf(5.0, sense.sight * 2.0), |[see, ..]| see * k * 1.3);
        let seen = away < reach && !hidden(ground, pos, at);
        let mut level = 0.0;
        if let Some([see, flee, calm]) = shy.filter(|_| seen) {
            level = if sense.still > calm {
                if flee > 0.0 && away <= 1.2 {
                    1.0
                } else {
                    0.0
                }
            } else if flee > 0.0 && away <= flee * if speed > 4.0 { 3.0 } else { k } {
                1.0
            } else if away <= see * k {
                0.6
            } else {
                0.3
            };
        } else if seen {
            let far = maxf(away, 0.01);
            let closing = f64::from(sense.vel.x) * ((f64::from(pos.x) - f64::from(at.x)) / far) + f64::from(sense.vel.y) * ((f64::from(pos.y) - f64::from(at.y)) / far);
            if away <= 2.0 || (closing > 2.0 && away < 10.0) {
                level = 1.0;
            } else if away < sense.sight {
                level = 0.6;
            } else if speed > 0.5 {
                level = 0.3;
            }
        }
        // 바람 아래에서는 냄새를 맡는다: 보이지 않아도 그쪽을 본다(냄새만으로는 달아나지 않는다)
        let gust = f64::from(sense.wind.len());
        if nose > 0.0 && gust > 0.5 && away > 0.01 && away <= nose * minf(1.0, gust / 3.0) && shy.is_some_and(|s| sense.still <= s[2]) {
            let along = (f64::from(pos.x) - f64::from(at.x)) / away * f64::from(sense.wind.x) / gust + (f64::from(pos.y) - f64::from(at.y)) / away * f64::from(sense.wind.y) / gust;
            if along > 0.75 {
                level = maxf(level, 0.6);
            }
        }
        if sense.noise > 0.0 && away <= sense.noise {
            // 성격 있는 종은 소리만으로는 달아나지 않고 본다. 큰 포식자는 발소리에 비키지 않는다
            level = maxf(level, if shy.is_none() && speed > 4.0 && away < sense.noise * 0.35 { 0.9 } else { 0.65 });
            if shy.is_some_and(|s| s[1] <= 0.0) {
                level = minf(level, 0.6);
            }
            // 소리는 한 번만 나도 고개가 번쩍 든다
            if level > self.alert {
                self.alert = level;
                self.x = f64::from(at.x);
                self.y = f64::from(at.y);
                self.age = 0.0;
            }
        }
        if seen && away < 6.0 {
            self.x = f64::from(at.x);
            self.y = f64::from(at.y);
        }
        let mut alert = self.alert;
        if level > 0.0 && level >= alert - 0.05 {
            alert = if level > alert { minf(level, alert + dt * 2.5) } else { level };
            self.x = f64::from(at.x);
            self.y = f64::from(at.y);
            self.age = 0.0;
        } else {
            self.age += dt;
            if self.age > 3.0 {
                alert = maxf(level, alert - dt * 0.2);
            }
        }
        let mut fleeing = self.flee_left;
        if fleeing > 0.0 {
            fleeing = maxf(0.0, fleeing - dt);
            if level >= 0.3 {
                fleeing = maxf(fleeing, 2.5);
            }
            if fleeing == 0.0 {
                alert = minf(alert, 0.6);
                self.age = 0.0;
            }
        } else if alert >= 0.8 {
            fleeing = 1.5;
            self.detour = 0;
            self.block = 0.0;
        }
        self.alert = alert;
        self.flee_left = fleeing;
        if fleeing > 0.0 {
            Mode::Flee
        } else if alert >= 0.5 {
            Mode::Look
        } else if alert >= 0.25 {
            Mode::Ear
        } else {
            Mode::Calm
        }
    }

    /// 더 다가오면 몸을 돌려 몇 걸음 물러난다
    pub fn backs(&self, pos: V2, sense: &Sense, back: f64) -> bool {
        let from = self.at();
        let away = pos.dist(from);
        let k = if sense.speed > 4.0 {
            2.0
        } else if sense.speed < 0.3 {
            0.5
        } else {
            1.0
        };
        if away > back * k || away <= 0.01 {
            return false;
        }
        let closing = f64::from(sense.vel.x) * ((f64::from(pos.x) - f64::from(from.x)) / away) + f64::from(sense.vel.y) * ((f64::from(pos.y) - f64::from(from.y)) / away);
        closing > 0.3
    }

    pub fn around(ground: &mut Ground, pos: V2, by: V2, heading: f64, loco: Loco) -> V2 {
        let m = Mind { x: f64::from(by.x), y: f64::from(by.y), ..Mind::new(pos) };
        m.escape(ground, pos, heading, loco)
    }

    pub fn escape(&self, ground: &mut Ground, pos: V2, heading: f64, loco: Loco) -> V2 {
        const TURNS: [f64; 7] = [0.0, 0.7, -0.7, 1.4, -1.4, 2.1, -2.1];
        let from = self.at();
        let base = if pos != from { pos.sub(from).angle() } else { heading };
        let skip = clampf((self.detour % 7) as f64, 0.0, 6.0) as usize;
        for i in 0..7 {
            let dir = V2::from_angle(base + TURNS[(i + skip) % 7]);
            if !ground.forbidden(pos.add(dir.mul(3.0)), loco) && !ground.forbidden(pos.add(dir.mul(8.0)), loco) {
                return pos.add(dir.mul(12.0));
            }
        }
        pos.add(V2::from_angle(base + TURNS[skip]).mul(12.0))
    }

    pub fn blocked(&mut self, went: f64, speed: f64, dt: f64) {
        let mut block = if went < 0.3 * speed * dt || went <= 0.0 { self.block + dt } else { 0.0 };
        if block >= 0.4 {
            self.detour += 1;
            block = 0.0;
        }
        self.block = block;
    }
}

/// 가만히 선 사람을 돌아가는 거리
pub fn room(shy: Option<[f64; 3]>) -> f64 {
    match shy {
        None => 6.0,
        Some([_, flee, _]) if flee <= 0.0 => 8.0,
        Some([_, flee, _]) => clampf(flee * 0.7, 2.5, 6.0),
    }
}

/// 땅이 눈높이 선을 가리면 지금 자리를 모른다
fn hidden(ground: &mut Ground, pos: V2, at: V2) -> bool {
    if ground.heights.is_empty() {
        return false;
    }
    let mine = ground.snap_y(pos, 0.0, Loco::Land) + 0.3;
    let theirs = ground.snap_y(at, 0.0, Loco::Land) + 1.5;
    (1..6).any(|i| {
        let f = f64::from(i) / 6.0;
        let w = f as f32;
        let p = V2 { x: pos.x + (at.x - pos.x) * w, y: pos.y + (at.y - pos.y) * w };
        ground.snap_y(p, 0.0, Loco::Land) > mine + (theirs - mine) * f
    })
}
