//! island/ecology/ecosystem.gd 의 60분 틱 하나. 상태의 주인은 GDScript 이고 여기는 받아서 계산해 돌려준다.
//! 저장은 f32/i32, 중간 계산은 f64, 곱하고 나누는 순서까지 GDScript 와 같아야 한다.
//! eco_base.gd 의 상수나 ecosystem.gd 의 식을 고치면 여기도 고치고 PATCH_eco_native.gd 로 견준다.
// exp, sin 은 엔진 것을 부른다. Rust(MSVC)의 것은 끝자리가 달라 f32 저장값이 갈린다(r_starv 에서 실제로 갈렸다).
use godot::global::{exp, sin};
use godot::prelude::*;
use std::time::Instant;

/// GDScript 의 상수. 값을 고쳐도 따라오게 표와 함께 받는다(식이 바뀌면 여기 코드도 고친다).
#[derive(Default)]
struct Consts {
    cell_cap_p: f64,
    browse_rate: f64,
    refuge_p: f64,
    refuge_d: f64,
    prey_half: f64,
    diet_switch: f64,
    max_take: f64,
    move_rate: f64,
    density_mix: f64,
    fruit_rate: f64,
    hunger_rate: f64,
    gather: f64,
    cache_decay: f64,
    decomp: f64,
    rain_gain: f64,
    field_capacity: f64,
    drainage: f64,
    mig_plan: i64,
    mig_apply: i64,
    nutrient_cap: f64,
}

const RECENT_MAX: usize = 64;
const M32: i64 = 0xffff_ffff;
const IDLE: i64 = 5;

// GDScript 의 clampf, maxf, minf 와 같은 비교 순서
#[inline]
fn clampf(v: f64, a: f64, b: f64) -> f64 {
    if v < a { a } else if v > b { b } else { v }
}
#[inline]
fn maxf(a: f64, b: f64) -> f64 {
    if a > b { a } else { b }
}
#[inline]
fn minf(a: f64, b: f64) -> f64 {
    if a < b { a } else { b }
}

/// initialize/restore 뒤에 한 번만 받는, 틱에서 바뀌지 않는 표
#[derive(Default)]
struct Tables {
    width: usize, total: usize, np: usize, na: usize, nr: usize, seed: i64,
    k: Consts,
    biome_ids: Vec<u8>, flooded: Vec<u8>, land: Vec<i32>, region: Vec<i32>,
    p_suit: Vec<f32>, p_growth: Vec<f32>, p_mort: Vec<f32>, p_water: Vec<f32>, p_pollinated: Vec<u8>, p_dispersed: Vec<u8>,
    a_cap: Vec<f32>, cache_days: Vec<f32>, a_food: Vec<f32>, a_prey: Vec<f32>, a_birth: Vec<f32>, a_death: Vec<f32>,
    a_weight: Vec<f32>, a_cellcap: Vec<f32>, a_regcap: Vec<f32>,
    diet_plants: Vec<Vec<usize>>, diet_prey: Vec<Vec<usize>>, diet_size: Vec<i32>, pollinates: Vec<Vec<usize>>, disperses: Vec<Vec<usize>>,
}

/// GDScript 의 배열을 그 자리에서 고치는 상태. 단계와 번호(phase, cursor, mig_*)까지 GDScript 의 step() 과 같아서,
/// 어느 조각 사이에서든 저장하거나 동물, 식물을 바꿔도 GDScript 판과 똑같이 이어진다.
struct State<'a> {
    tick_index: i64, total_minutes: i64, p_minutes: i64, p_rain: f64, p_evap: f64,
    phase: i64, cursor: usize, mig_sp: usize, mig_stage: i64,
    moisture: &'a mut [f32], nutrients: &'a mut [f32], detritus: &'a mut [f32], bio: &'a mut [f32], fruit: &'a mut [f32], cache: &'a mut [f32],
    cd: &'a mut [i32], cnt: &'a mut [i32], tot: &'a mut [i32], led: &'a mut [i32], out: Vec<i32>,
    poll: &'a mut [f32], disp: &'a mut [f32], r_starv: &'a mut [f32], r_birth: &'a mut [f32], r_nat: &'a mut [f32],
    sup: &'a mut [f32], req: &'a mut [f32], eat: &'a mut [f32], r_pred: &'a mut [f32], prey_fill: &'a mut [f32], prey_best: &'a mut [f32],
    rn: &'a mut [i32], moved: &'a mut [i32], recent: Vec<i32>, kills: Vec<i32>,
    mv: Vec<(usize, usize, i32)>,
}

impl State<'_> {
    fn u(&self, t: &Tables, cell: i64, key: i64) -> f64 {
        let mut x = (t.seed & 0xffffff).wrapping_mul(39916801).wrapping_add(self.tick_index.wrapping_mul(1598334677)).wrapping_add(cell.wrapping_mul(1821285621)).wrapping_add(key.wrapping_mul(889305853)) & M32;
        x = (x ^ (x >> 16)).wrapping_mul(73244475) & M32;
        x = (x ^ (x >> 16)).wrapping_mul(73244475) & M32;
        ((x ^ (x >> 16)) & 0xffffff) as f64 / 16777216.0
    }

    fn soil_cell(&mut self, t: &Tables, c: usize, dt: f64, rain_add: f64) {
        let bid = t.biome_ids[c];
        let floor_m = if bid == 0 { 0.7 } else if bid == 1 { 0.6 } else { 0.3 };
        let m = self.moisture[c] as f64;
        let nm = if t.flooded[c] != 0 {
            1.0
        } else {
            let drained = m - maxf(0.0, m - t.k.field_capacity) * (1.0 - exp(-t.k.drainage * dt));
            clampf(drained + rain_add - self.p_evap * dt, floor_m, 1.0)
        };
        let d0 = self.detritus[c] as f64;
        let dec = d0 * clampf(1.0 - exp(-t.k.decomp * (0.25 + 0.75 * nm) * dt), 0.0, 1.0);
        self.moisture[c] = nm as f32;
        self.detritus[c] = maxf(0.0, d0 - dec) as f32;
        self.nutrients[c] = minf(self.nutrients[c] as f64 + dec, t.k.nutrient_cap) as f32;
    }

    fn plant_cell(&mut self, t: &Tables, c: usize, dt: f64, grow: f64) {
        let bid = t.biome_ids[c] as usize;
        let moist = self.moisture[c] as f64;
        let nutr = clampf(self.nutrients[c] as f64 / 5.0, 0.1, 1.0);
        let r = t.region[c] as usize;
        let mut litter = 0.0f64;
        for p in 0..t.np {
            let i = p * t.total + c;
            let pr = p * t.nr + r;
            let old_cd = self.cd[i] as i64;
            if old_cd > 0 {
                self.cd[i] = (old_cd - self.p_minutes).max(0) as i32;
            }
            let b0 = self.bio[i] as f64;
            let suit = t.p_suit[p * 8 + bid] as f64;
            if b0 <= 0.0 {
                if self.disp[pr] as f64 > 0.0 && suit >= 0.5 {
                    self.bio[i] = (2.0 * self.disp[pr] as f64 * minf(1.0, dt)) as f32;
                }
                continue;
            }
            let env = suit * clampf(1.0 - (moist - t.p_water[p] as f64).abs() * 1.4, 0.05, 1.0) * nutr;
            let a_days = (self.p_minutes - old_cd).max(0) as f64 / 1440.0;
            let mut gain = minf(maxf(0.0, t.k.cell_cap_p - b0), b0 * t.p_growth[p] as f64 * grow * env * maxf(0.0, 1.0 - b0 / t.k.cell_cap_p) * a_days);
            if t.p_dispersed[p] == 1 {
                gain *= 0.6 + 0.4 * self.disp[pr] as f64;
            }
            let loss = b0 * clampf((t.p_mort[p] as f64 + (1.0 - env) * 0.06) * dt, 0.0, 0.95);
            let b1 = clampf(b0 + gain - loss, 0.0, t.k.cell_cap_p);
            let mut f1 = self.fruit[i] as f64;
            if a_days > 0.0 {
                let mut target = 0.0;
                if b1 >= t.k.cell_cap_p * 0.45 && env >= 0.25 {
                    target = b1 * 0.35;
                    if t.p_pollinated[p] == 1 {
                        target *= 0.3 + 0.7 * self.poll[pr] as f64;
                    }
                }
                f1 += (target - f1) * minf(1.0, t.k.fruit_rate * a_days);
            }
            self.bio[i] = b1 as f32;
            self.fruit[i] = clampf(f1, 0.0, b1 * 0.5) as f32;
            litter += loss;
            self.sup[pr] = (self.sup[pr] as f64 + (maxf(0.0, b1 - t.k.refuge_p) + self.fruit[i] as f64)) as f32;
        }
        self.detritus[c] = (self.detritus[c] as f64 + litter) as f32;
        let k = t.np * t.nr + r;
        self.sup[k] = (self.sup[k] as f64 + maxf(0.0, self.detritus[c] as f64 - t.k.refuge_d)) as f32;
        for s in 0..t.na {
            let n = self.cnt[s * t.total + c];
            if n > 0 {
                let j = s * t.nr + r;
                self.rn[j] = self.rn[j].wrapping_add(n);
            }
        }
    }

    fn predation(&mut self, t: &Tables, dt: f64) {
        let na = t.na;
        let mut want = vec![0f32; na];
        let share = |tot: &[i32], j: usize| minf(1.0, tot[j] as f64 / maxf(1.0, t.k.prey_half * t.a_cap[j] as f64));
        for s in 0..na {
            for &j in &t.diet_prey[s] {
                // 드물어진 먹이는 덜 찾는다(제곱)
                let fill = share(self.tot, j);
                want[j] = (want[j] as f64 + self.tot[s] as f64 * t.a_prey[s] as f64 * dt * fill * fill / t.diet_size[s] as f64) as f32;
            }
        }
        let mut got = vec![0f32; na];
        for j in 0..na {
            let n = self.tot[j] as f64;
            let kill = minf(want[j] as f64, t.k.max_take * dt * n);
            self.r_pred[j] = if self.tot[j] > 0 { clampf(kill / n, 0.0, 1.0) } else { 0.0 } as f32;
            got[j] = if want[j] > 0.0 { kill / want[j] as f64 } else { 1.0 } as f32;
        }
        for s in 0..na {
            let (mut total, mut best) = (0.0, 0.0);
            for &j in &t.diet_prey[s] {
                let sh = share(self.tot, j) * got[j] as f64;
                total += sh / t.diet_size[s] as f64;
                best = maxf(best, sh);
            }
            self.prey_fill[s] = total as f32;
            self.prey_best[s] = best as f32;
        }
    }

    fn cache_request(&self, t: &Tables, s: usize, r: usize, n: i64, dt: f64) -> f64 {
        let daily = n as f64 * t.a_food[s] as f64;
        let space = maxf(0.0, daily * t.cache_days[s] as f64 - self.cache[s * t.nr + r] as f64);
        minf(space, daily * dt * t.k.gather)
    }

    fn region_step(&mut self, t: &Tables, r: usize, dt: f64, season: f64) {
        let nr = t.nr;
        for s in 0..t.na {
            let n = self.rn[s * nr + r] as i64;
            self.cache[s * nr + r] = (self.cache[s * nr + r] as f64 * exp(-dt / t.k.cache_decay)) as f32;
            let items = &t.diet_plants[s];
            if n <= 0 || items.is_empty() {
                continue;
            }
            let mut have = 0.0;
            for &k in items {
                have += self.sup[k * nr + r] as f64;
            }
            if have <= 0.0 {
                continue;
            }
            let mut need = n as f64 * t.a_food[s] as f64 * dt * items.len() as f64 / t.diet_size[s] as f64;
            if t.cache_days[s] > 0.0 && t.diet_prey[s].is_empty() {
                need += self.cache_request(t, s, r, n, dt);
            }
            for &k in items {
                let i = k * nr + r;
                self.req[i] = (self.req[i] as f64 + need * self.sup[i] as f64 / have) as f32;
            }
        }
        for k in 0..=t.np {
            let i = k * nr + r;
            if self.sup[i] > 0.0 && self.req[i] > 0.0 {
                let sup = self.sup[i] as f64;
                self.eat[i] = (minf(self.req[i] as f64, t.k.browse_rate * sup * dt) / sup) as f32;
            }
        }
        for p in 0..t.np {
            self.poll[p * nr + r] = 0.0;
            self.disp[p * nr + r] = 0.0;
        }
        for s in 0..t.na {
            let sr = s * nr + r;
            let n = self.rn[sr] as i64;
            if n <= 0 {
                continue;
            }
            let items = &t.diet_plants[s];
            let (mut have, mut got) = (0.0, 0.0);
            for &k in items {
                let i = k * nr + r;
                let sup = self.sup[i] as f64;
                have += sup;
                if sup > 0.0 {
                    got += sup * minf(1.0, t.k.browse_rate * sup * dt / maxf(0.000001, self.req[i] as f64));
                }
            }
            let mut q = self.prey_fill[s] as f64;
            let mut best = self.prey_best[s] as f64;
            let mut fill = if have > 0.0 { got / have } else { 0.0 };
            if t.cache_days[s] > 0.0 && t.diet_prey[s].is_empty() {
                let meal = n as f64 * t.a_food[s] as f64 * dt;
                let gathered = (meal + self.cache_request(t, s, r, n, dt)) * fill;
                let available = gathered + self.cache[sr] as f64;
                self.cache[sr] = maxf(0.0, available - meal) as f32;
                fill = if meal > 0.0 { minf(1.0, available / meal) } else { 1.0 };
            }
            q += fill * items.len() as f64 / t.diet_size[s] as f64;
            best = maxf(best, fill);
            q = clampf(q + t.k.diet_switch * maxf(0.0, best - q), 0.0, 1.0);
            let cap = t.a_regcap[sr] as f64;
            let island = (self.tot[s] as i64 + self.out[s] as i64) as f64 / maxf(1.0, t.a_cap[s] as f64);
            let density = (n as f64 + t.k.density_mix * island) / (cap + t.k.density_mix);
            // Population.daily_rates
            let days = maxf(0.0, dt);
            let qq = clampf(q, 0.0, 1.0);
            self.r_nat[s] = (1.0 - exp(-maxf(0.0, t.a_death[s] as f64) * days)) as f32;
            self.r_starv[sr] = (1.0 - exp(-t.k.hunger_rate * (1.0 - qq) * (1.0 - qq) * days)) as f32;
            let breed = maxf(0.0, t.a_birth[s] as f64) * maxf(0.0, 1.0 + 0.25 * season) * qq * qq * maxf(0.0, 1.0 - density);
            self.r_birth[sr] = (1.0 - exp(-breed * days)) as f32;
            let visit = minf(1.0, n as f64 * q / maxf(1.0, 0.25 * cap));
            for &p in &t.pollinates[s] {
                let i = p * nr + r;
                self.poll[i] = minf(1.0, self.poll[i] as f64 + visit) as f32;
            }
            for &p in &t.disperses[s] {
                let i = p * nr + r;
                self.disp[i] = minf(1.0, self.disp[i] as f64 + visit) as f32;
            }
        }
    }

    fn pop_cell(&mut self, t: &Tables, c: usize) {
        let r = t.region[c] as usize;
        for p in 0..t.np {
            let frac = self.eat[p * t.nr + r] as f64;
            if frac > 0.0 {
                let i = p * t.total + c;
                let mut b = self.bio[i] as f64;
                self.fruit[i] = (self.fruit[i] as f64 * (1.0 - frac)) as f32;
                if b > t.k.refuge_p {
                    b -= (b - t.k.refuge_p) * frac;
                    self.bio[i] = b as f32;
                    self.fruit[i] = minf(self.fruit[i] as f64, b * 0.5) as f32;
                }
            }
        }
        let mut d = self.detritus[c] as f64;
        if d > t.k.refuge_d {
            d -= (d - t.k.refuge_d) * self.eat[t.np * t.nr + r] as f64;
        }
        for s in 0..t.na {
            let i = s * t.total + c;
            let n = self.cnt[i] as i64;
            if n <= 0 {
                continue;
            }
            let j = s * t.nr + r;
            let (cc, k) = (c as i64, s as i64 * 8);
            let pred = n.min((n as f64 * self.r_pred[s] as f64 + self.u(t, cc, k + 1)) as i64);
            let nat = (n - pred).min(((n - pred) as f64 * self.r_nat[s] as f64 + self.u(t, cc, k + 2)) as i64);
            let starv = (n - pred - nat).min(((n - pred - nat) as f64 * self.r_starv[j] as f64 + self.u(t, cc, k + 3)) as i64);
            let alive = n - pred - nat - starv;
            let born = (alive as f64 * self.r_birth[j] as f64 + self.u(t, cc, k + 4)) as i64;
            self.cnt[i] = (alive + born) as i32;
            self.tot[s] = self.tot[s].wrapping_add((alive + born - n) as i32);
            let l = s * 7;
            for (slot, v) in [(1, born), (2, nat), (3, starv), (4, pred)] {
                self.led[l + slot] = self.led[l + slot].wrapping_add(v as i32);
            }
            d += 0.5 * (nat + starv) as f64;
            if pred > 0 {
                if self.recent.len() < RECENT_MAX {
                    self.recent.push(c as i32);
                }
                let killer = self.killer(t, s, c, r);
                self.kills.extend_from_slice(&[s as i32, c as i32, killer]);
            }
        }
        self.detritus[c] = d as f32;
    }

    /// ecosystem.gd 의 _killer 와 같은 식
    fn killer(&self, t: &Tables, victim: usize, c: usize, r: usize) -> i32 {
        let pick = |count: &dyn Fn(usize) -> i32| {
            let (mut best, mut most) = (-1, 0.0);
            for s in 0..t.na {
                let n = count(s);
                if n > 0 && t.diet_prey[s].contains(&victim) {
                    let w = n as f64 * t.a_prey[s] as f64;
                    if w > most {
                        (best, most) = (s as i32, w);
                    }
                }
            }
            best
        };
        let near = pick(&|s| self.cnt[s * t.total + c]);
        if near >= 0 {
            near
        } else {
            pick(&|s| self.rn[s * t.nr + r])
        }
    }

    fn plan_cell(&mut self, t: &Tables, s: usize, c: usize, rate: f64, key: i64) {
        let off = s * t.total;
        let w = t.width;
        let n = self.cnt[off + c] as i64;
        if n <= 0 {
            return;
        }
        let mut x = key.wrapping_mul(1598334677).wrapping_add((c as i64).wrapping_mul(1821285621)) & M32;
        x = (x ^ (x >> 16)).wrapping_mul(73244475) & M32;
        x = (x ^ (x >> 16)).wrapping_mul(73244475) & M32;
        x ^= x >> 16;
        let mut r = rate;
        if n as f64 > 2.0 * t.a_cellcap[off + c] as f64 + 1.0 {
            r = minf(1.0, rate * 2.5);
        }
        let movers = n.min((n as f64 * r + (x & 0xffffff) as f64 / 16777216.0) as i64);
        if movers <= 0 {
            return;
        }
        let ci = c as i64;
        let ids = [ci - w as i64, if !c.is_multiple_of(w) { ci - 1 } else { -1 }, if c % w < w - 1 { ci + 1 } else { -1 }, ci + w as i64];
        let mut ws = [0.0f64; 4];
        let mut sum = 0.0;
        for k in 0..4 {
            let d = ids[k];
            if d >= 0 && d < t.total as i64 {
                let e = off + d as usize;
                let wt = t.a_weight[e] as f64;
                if wt > 0.0 {
                    ws[k] = wt / (1.0 + self.cnt[e] as f64 / maxf(0.05, t.a_cellcap[e] as f64) * 0.25);
                    sum += ws[k];
                }
            }
        }
        if sum <= 0.0 {
            return;
        }
        let group = (movers + 7) / 8;
        let mut left = movers;
        while left > 0 {
            x = (x ^ (x >> 13)).wrapping_mul(73244475).wrapping_add(2654435761) & M32;
            let mut pick = ((x >> 8) & 0xffffff) as f64 / 16777216.0 * sum;
            let mut chosen = 3;
            for (k, &wk) in ws.iter().enumerate() {
                if wk > 0.0 {
                    chosen = k;
                    pick -= wk;
                    if pick <= 0.0 {
                        break;
                    }
                }
            }
            let amount = group.min(left);
            left -= amount;
            self.mv.push((c, ids[chosen] as usize, amount as i32));
        }
    }

    /// ecosystem.gd 의 _do_migration 과 같은 작업 하나. 끝나면 true.
    fn migration_unit(&mut self, t: &Tables, dt: f64) -> bool {
        if self.mig_sp >= t.na {
            return true;
        }
        let s = self.mig_sp;
        if self.mig_stage == 0 {
            if self.cursor == 0 {
                self.moved[s] = 0;
            }
            let end = t.land.len().min(self.cursor + t.k.mig_plan as usize);
            let key = ((t.seed & 0xffffff).wrapping_mul(31).wrapping_add(self.tick_index.wrapping_mul(1009)).wrapping_add(s as i64)) & 0x7fffffff;
            let rate = minf(0.5, t.k.move_rate * dt);
            for i in self.cursor..end {
                self.plan_cell(t, s, t.land[i] as usize, rate, key);
            }
            self.cursor = end;
            if self.cursor >= t.land.len() {
                self.mig_stage = 1;
                self.cursor = 0;
            }
        } else {
            let base = s * t.total;
            let end = self.mv.len().min(self.cursor + t.k.mig_apply as usize);
            for e in self.cursor..end {
                let (from, to, amount) = self.mv[e];
                let f = base + from;
                let take = amount.min(self.cnt[f]);
                self.cnt[f] -= take;
                self.cnt[base + to] = self.cnt[base + to].wrapping_add(take);
                self.moved[s] = self.moved[s].wrapping_add(take);
            }
            self.cursor = end;
            if self.cursor >= self.mv.len() {
                self.mv.clear();
                self.mig_stage = 0;
                self.mig_sp += 1;
                self.cursor = 0;
            }
        }
        self.mig_sp >= t.na
    }

    /// ecosystem.gd step() 의 반복 그대로. budget_usec 이 0 이면 끝까지. 돌려주는 값은 한 작업 수.
    fn run(&mut self, t: &Tables, budget_usec: i64) -> i64 {
        let t0 = Instant::now();
        let mut processed = 0i64;
        let ln = t.land.len();
        let dt = self.p_minutes as f64 / 1440.0;
        let season = sin(std::f64::consts::TAU * (self.total_minutes as f64 / 1440.0 - 30.0) / 365.0);
        let rain_add = self.p_rain * (self.p_minutes as f64 / 60.0) * t.k.rain_gain;
        let grow = 1.0 + 0.3 * season;
        while self.phase != IDLE {
            let c = self.cursor;
            // 칸 하나짜리 작업은 작아서 시계를 가끔만 본다
            let mut cell_unit = true;
            match self.phase {
                0 => {
                    if c >= ln {
                        (self.phase, self.cursor) = (1, 0);
                        continue;
                    }
                    self.soil_cell(t, t.land[c] as usize, dt, rain_add);
                    self.cursor += 1;
                }
                1 => {
                    if c >= ln {
                        (self.phase, self.cursor) = (2, 0);
                        continue;
                    }
                    self.plant_cell(t, t.land[c] as usize, dt, grow);
                    self.cursor += 1;
                }
                2 => {
                    if c > t.nr {
                        (self.phase, self.cursor) = (3, 0);
                        continue;
                    }
                    cell_unit = false;
                    if c == 0 {
                        self.predation(t, dt);
                    } else {
                        self.region_step(t, c - 1, dt, season);
                    }
                    self.cursor += 1;
                }
                3 => {
                    if c >= ln {
                        (self.phase, self.cursor, self.mig_sp, self.mig_stage) = (4, 0, 0, 0);
                        continue;
                    }
                    self.pop_cell(t, t.land[c] as usize);
                    self.cursor += 1;
                }
                _ => {
                    cell_unit = false;
                    if self.migration_unit(t, dt) {
                        (self.phase, self.cursor, self.mig_sp) = (IDLE, 0, 0);
                        self.tick_index += 1;
                        self.total_minutes += self.p_minutes;
                        self.p_minutes = 0;
                    }
                }
            }
            processed += 1;
            if budget_usec > 0 && (!cell_unit || processed % 8 == 0 || budget_usec < 100) && t0.elapsed().as_micros() as i64 >= budget_usec {
                break;
            }
        }
        processed
    }
}

fn get<T: FromGodot>(d: &VarDictionary, k: &str) -> Option<T> {
    d.get(k)?.try_to::<T>().ok()
}
fn floats(d: &VarDictionary, k: &str, len: usize) -> Option<Vec<f32>> {
    let a = get::<PackedFloat32Array>(d, k)?;
    (a.len() == len).then(|| a.to_vec())
}
fn ints(d: &VarDictionary, k: &str, len: usize) -> Option<Vec<i32>> {
    let a = get::<PackedInt32Array>(d, k)?;
    (a.len() == len).then(|| a.to_vec())
}
fn bytes(d: &VarDictionary, k: &str, len: usize) -> Option<Vec<u8>> {
    let a = get::<PackedByteArray>(d, k)?;
    (a.len() == len).then(|| a.to_vec())
}
/// 동물마다 번호 목록 하나. 번호는 0..limit 안이어야 한다.
fn lists(d: &VarDictionary, k: &str, len: usize, limit: usize) -> Option<Vec<Vec<usize>>> {
    let a = get::<VarArray>(d, k)?;
    if a.len() != len {
        return None;
    }
    a.iter_shared()
        .map(|v| {
            let row = v.try_to::<PackedInt32Array>().ok()?;
            row.as_slice().iter().map(|&x| usize::try_from(x).ok().filter(|&x| x < limit)).collect()
        })
        .collect()
}

fn read_tables(d: &VarDictionary) -> Option<Tables> {
    let size = |k: &str, max: i64| get::<i64>(d, k).filter(|v| (0..=max).contains(v)).map(|v| v as usize);
    let (width, total, np, na, nr) = (size("width", 4096)?, size("total", 1 << 22)?, size("np", 256)?, size("na", 256)?, size("nr", 1 << 16)?);
    if width == 0 || total == 0 || total % width != 0 {
        return None;
    }
    let land_in = get::<PackedInt32Array>(d, "land_cells")?;
    let c = get::<VarDictionary>(d, "consts")?;
    let k = Consts {
        cell_cap_p: get(&c, "cell_cap_p")?,
        browse_rate: get(&c, "browse_rate")?,
        refuge_p: get(&c, "refuge_p")?,
        refuge_d: get(&c, "refuge_d")?,
        prey_half: get(&c, "prey_half")?,
        diet_switch: get(&c, "diet_switch")?,
        max_take: get(&c, "max_take")?,
        move_rate: get(&c, "move_rate")?,
        density_mix: get(&c, "density_mix")?,
        fruit_rate: get(&c, "fruit_rate")?,
        hunger_rate: get(&c, "hunger_rate")?,
        gather: get(&c, "gather")?,
        cache_decay: get(&c, "cache_decay")?,
        decomp: get(&c, "decomp")?,
        rain_gain: get(&c, "rain_gain")?,
        field_capacity: get(&c, "field_capacity")?,
        drainage: get(&c, "drainage")?,
        mig_plan: get(&c, "mig_plan").filter(|&v: &i64| v > 0)?,
        mig_apply: get(&c, "mig_apply").filter(|&v: &i64| v > 0)?,
        nutrient_cap: f64::INFINITY,
    };
    // 옛 ecosystem.gd 는 상한을 넘기지 않는다: 없으면 상한 없음
    let k = Consts { nutrient_cap: get(&c, "nutrient_cap").unwrap_or(k.nutrient_cap), ..k };
    let t = Tables {
        width, total, np, na, nr, k,
        seed: get(d, "seed")?,
        biome_ids: bytes(d, "biome_ids", total)?,
        flooded: bytes(d, "flooded", total)?,
        land: land_in.to_vec(),
        region: ints(d, "region", total)?,
        p_suit: floats(d, "p_suit", np * 8)?,
        p_growth: floats(d, "p_growth", np)?,
        p_mort: floats(d, "p_mort", np)?,
        p_water: floats(d, "p_water", np)?,
        p_pollinated: bytes(d, "p_pollinated", np)?,
        p_dispersed: bytes(d, "p_dispersed", np)?,
        a_cap: floats(d, "a_cap", na)?,
        cache_days: floats(d, "cache_days", na)?,
        a_food: floats(d, "a_food", na)?,
        a_prey: floats(d, "a_prey", na)?,
        a_birth: floats(d, "a_birth", na)?,
        a_death: floats(d, "a_death", na)?,
        a_weight: floats(d, "a_weight", na * total)?,
        a_cellcap: floats(d, "a_cellcap", na * total)?,
        a_regcap: floats(d, "a_regcap", na * nr)?,
        diet_plants: lists(d, "diet_plants", na, np + 1)?,
        diet_prey: lists(d, "diet_prey", na, na)?,
        diet_size: ints(d, "diet_size", na)?,
        pollinates: lists(d, "pollinates", na, np)?,
        disperses: lists(d, "disperses", na, np)?,
    };
    let land_ok = t.land.iter().all(|&c| c >= 0 && (c as usize) < total && t.biome_ids[c as usize] < 8 && t.region[c as usize] >= 0 && (t.region[c as usize] as usize) < nr);
    land_ok.then_some(t)
}

const FLOATS: [&str; 17] = ["moisture", "nutrients", "detritus", "bio", "fruit", "cache", "poll", "disp", "r_starv", "r_birth", "r_nat", "sup", "req", "eat", "r_pred", "prey_fill", "prey_best"];
const INTS: [&str; 10] = ["cd", "cnt", "tot", "led", "rn", "moved", "recent", "mv_from", "mv_to", "mv_amt"];

/// GDScript 가 놓아준 배열을 잠깐 맡는다. 어떻게 끝나든(패닉 포함) 사전에 돌려놓는다.
struct Held {
    d: VarDictionary,
    f: [PackedFloat32Array; 17],
    i: [PackedInt32Array; 10],
}

impl Drop for Held {
    fn drop(&mut self) {
        for (k, v) in FLOATS.iter().zip(&self.f) {
            self.d.set(*k, v);
        }
        for (k, v) in INTS.iter().zip(&self.i) {
            self.d.set(*k, v);
        }
    }
}

/// 길이와 번호가 맞는지 먼저 다 본다. 하나라도 다르면 None 이고 사전은 그대로다.
fn check(d: &VarDictionary, t: &Tables) -> Option<()> {
    let (total, np, na, nr) = (t.total, t.np, t.na, t.nr);
    let food = (np + 1) * nr;
    let f = [total, total, total, np * total, np * total, na * nr, np * nr, np * nr, na * nr, na * nr, na, food, food, food, na, na, na];
    for (k, len) in FLOATS.iter().zip(f) {
        (get::<PackedFloat32Array>(d, k)?.len() == len).then_some(())?;
    }
    for (k, len) in INTS.iter().zip([np * total, na * total, na, na * 7, na * nr, na]) {
        (get::<PackedInt32Array>(d, k)?.len() == len).then_some(())?;
    }
    get::<PackedInt32Array>(d, "recent")?;
    let (from, to, amt) = (get::<PackedInt32Array>(d, "mv_from")?, get::<PackedInt32Array>(d, "mv_to")?, get::<PackedInt32Array>(d, "mv_amt")?);
    let cell = |&c: &i32| c >= 0 && (c as usize) < total;
    (from.len() == to.len() && to.len() == amt.len() && from.as_slice().iter().all(cell) && to.as_slice().iter().all(cell)).then_some(())
}

fn step(d: &VarDictionary, t: &Tables, budget_usec: i64) -> Option<i64> {
    check(d, t)?;
    let num = |k: &str| get::<i64>(d, k).filter(|&v| v >= 0);
    let (tick_index, total_minutes, p_minutes) = (num("tick_index")?, num("total_minutes")?, num("p_minutes")?);
    let (phase, cursor, mig_sp, mig_stage) = (num("phase")?, num("cursor")? as usize, num("mig_sp")? as usize, num("mig_stage")?);
    let (p_rain, p_evap) = (get::<f64>(d, "p_rain")?, get::<f64>(d, "p_evap")?);
    let out = ints(d, "out", t.na)?;
    // "kills" 는 없어도 된다(옛 섬 스크립트). 있으면 이어 적어 돌려준다
    let kills_in = get::<PackedInt32Array>(d, "kills");
    let has_kills = kills_in.is_some();
    let kills: Vec<i32> = kills_in.map(|a| a.to_vec()).unwrap_or_default();

    // 배열을 꺼내고 사전 쪽 참조를 지운다. 혼자 쥐고 있으므로 고칠 때 복사가 없다.
    let mut held = Held { d: d.clone(), f: std::array::from_fn(|_| PackedFloat32Array::new()), i: std::array::from_fn(|_| PackedInt32Array::new()) };
    for (k, v) in FLOATS.iter().zip(&mut held.f) {
        *v = get(&held.d, k)?;
        held.d.set(*k, &Variant::nil());
    }
    for (k, v) in INTS.iter().zip(&mut held.i) {
        *v = get(&held.d, k)?;
        held.d.set(*k, &Variant::nil());
    }
    let (processed, recent, kills, mv, end) = {
        let [moisture, nutrients, detritus, bio, fruit, cache, poll, disp, r_starv, r_birth, r_nat, sup, req, eat, r_pred, prey_fill, prey_best] = &mut held.f;
        let [cd, cnt, tot, led, rn, moved, recent, mv_from, mv_to, mv_amt] = &mut held.i;
        let mut s = State {
            tick_index, total_minutes, p_minutes, p_rain, p_evap, phase, cursor, mig_sp, mig_stage,
            moisture: moisture.as_mut_slice(), nutrients: nutrients.as_mut_slice(), detritus: detritus.as_mut_slice(),
            bio: bio.as_mut_slice(), fruit: fruit.as_mut_slice(), cache: cache.as_mut_slice(),
            cd: cd.as_mut_slice(), cnt: cnt.as_mut_slice(), tot: tot.as_mut_slice(), led: led.as_mut_slice(), out,
            poll: poll.as_mut_slice(), disp: disp.as_mut_slice(), r_starv: r_starv.as_mut_slice(), r_birth: r_birth.as_mut_slice(), r_nat: r_nat.as_mut_slice(),
            sup: sup.as_mut_slice(), req: req.as_mut_slice(), eat: eat.as_mut_slice(), r_pred: r_pred.as_mut_slice(),
            prey_fill: prey_fill.as_mut_slice(), prey_best: prey_best.as_mut_slice(),
            rn: rn.as_mut_slice(), moved: moved.as_mut_slice(), recent: recent.to_vec(), kills,
            mv: mv_from.as_slice().iter().zip(mv_to.as_slice()).zip(mv_amt.as_slice()).map(|((&a, &b), &n)| (a as usize, b as usize, n)).collect(),
        };
        let processed = s.run(t, budget_usec);
        (processed, s.recent, s.kills, s.mv, [("phase", s.phase), ("cursor", s.cursor as i64), ("mig_sp", s.mig_sp as i64), ("mig_stage", s.mig_stage), ("tick_index", s.tick_index), ("total_minutes", s.total_minutes), ("p_minutes", s.p_minutes)])
    };
    held.i[6] = PackedInt32Array::from(recent.as_slice());
    if has_kills {
        held.d.set("kills", &PackedInt32Array::from(kills.as_slice()));
    }
    held.i[7] = mv.iter().map(|m| m.0 as i32).collect();
    held.i[8] = mv.iter().map(|m| m.1 as i32).collect();
    held.i[9] = mv.iter().map(|m| m.2).collect();
    for (k, v) in end {
        held.d.set(k, v);
    }
    Some(processed)
}

#[derive(GodotClass)]
#[class(base=RefCounted, init)]
pub struct BionEco {
    tables: Option<Tables>,
}

#[godot_api]
impl BionEco {
    /// 열쇠가 없거나 모양이 다르면 false
    #[func]
    fn set_tables(&mut self, d: VarDictionary) -> bool {
        self.tables = read_tables(&d);
        self.tables.is_some()
    }

    /// 틱을 budget_usec 만큼 이어 계산하고 d 안의 배열과 번호를 고친다. 실패하면 -1 (d 는 그대로).
    #[func]
    fn step(&self, d: VarDictionary, budget_usec: i64) -> i64 {
        self.tables.as_ref().and_then(|t| step(&d, t, budget_usec)).unwrap_or(-1)
    }
}
