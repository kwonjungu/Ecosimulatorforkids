//! 엔진 물건을 모르는 순수 계산. ecology/wander.gd, world/water.gd 와 같은 순서, 같은 정밀도로 센다.
//! GDScript 의 float 은 f64, Vector2 성분은 f32 이다. 섞이는 자리를 그대로 따른다.

use godot::builtin::{Callable, Vector2};
use godot::meta::ToGodot;
use std::f64::consts::{PI, TAU};

pub const MAX_CLIFF_SLOPE: f64 = 0.85;
const TIDE_PERIOD_MIN: f64 = 720.0;
const TIDE_AMPLITUDE_M: f64 = 0.85;

/// Godot 의 Vector2 (f32)
#[derive(Clone, Copy, Debug, PartialEq, Default)]
pub struct V2 {
    pub x: f32,
    pub y: f32,
}

impl V2 {
    pub const ZERO: V2 = V2 { x: 0.0, y: 0.0 };
    pub const INF: V2 = V2 { x: f32::INFINITY, y: f32::INFINITY };

    /// Vector2(float, float)
    pub fn of(x: f64, y: f64) -> V2 {
        V2 { x: x as f32, y: y as f32 }
    }
    pub fn add(self, o: V2) -> V2 {
        V2 { x: self.x + o.x, y: self.y + o.y }
    }
    pub fn sub(self, o: V2) -> V2 {
        V2 { x: self.x - o.x, y: self.y - o.y }
    }
    pub fn mul(self, s: f64) -> V2 {
        let s = s as f32;
        V2 { x: self.x * s, y: self.y * s }
    }
    pub fn div(self, s: f64) -> V2 {
        let s = s as f32;
        V2 { x: self.x / s, y: self.y / s }
    }
    pub fn dist2(self, o: V2) -> f64 {
        let dx = self.x - o.x;
        let dy = self.y - o.y;
        f64::from(dx * dx + dy * dy)
    }
    pub fn dist(self, o: V2) -> f64 {
        let dx = self.x - o.x;
        let dy = self.y - o.y;
        f64::from((dx * dx + dy * dy).sqrt())
    }
    pub fn angle(self) -> f64 {
        f64::from(f64::from(self.y).atan2(f64::from(self.x)) as f32)
    }
    pub fn from_angle(a: f64) -> V2 {
        let a = a as f32;
        V2 { x: f64::from(a).cos() as f32, y: f64::from(a).sin() as f32 }
    }
    pub fn len(self) -> f32 {
        (self.x * self.x + self.y * self.y).sqrt()
    }
    /// Vector2.normalized
    pub fn normalized(self) -> V2 {
        let l = self.len();
        if l == 0.0 {
            V2::ZERO
        } else {
            V2 { x: self.x / l, y: self.y / l }
        }
    }
    /// Vector2.limit_length
    pub fn limit_length(self, limit: f64) -> V2 {
        let (l, limit) = (self.len(), limit as f32);
        if l > 0.0 && limit < l {
            V2 { x: self.x / l * limit, y: self.y / l * limit }
        } else {
            self
        }
    }
    pub fn rotated(self, by: f64) -> V2 {
        let by = by as f32;
        let (s, c) = (f64::from(by).sin() as f32, f64::from(by).cos() as f32);
        V2 { x: self.x * c - self.y * s, y: self.x * s + self.y * c }
    }
}

// Godot 의 clampf, maxf, minf 는 NaN 에서 f64::clamp 와 다르게 움직인다(그리고 패닉하지 않는다)
pub fn clampf(v: f64, lo: f64, hi: f64) -> f64 {
    if v < lo {
        lo
    } else if v > hi {
        hi
    } else {
        v
    }
}
pub fn maxf(a: f64, b: f64) -> f64 {
    if a > b {
        a
    } else {
        b
    }
}
pub fn minf(a: f64, b: f64) -> f64 {
    if a < b {
        a
    } else {
        b
    }
}

fn is_equal_approx(a: f64, b: f64) -> bool {
    if a == b {
        return true;
    }
    let mut tol = 0.00001 * a.abs();
    if tol < 0.00001 {
        tol = 0.00001;
    }
    (a - b).abs() < tol
}

pub fn wrapf(value: f64, min: f64, max: f64) -> f64 {
    let range = max - min;
    if range.abs() < 0.00001 {
        return min;
    }
    let result = value - range * ((value - min) / range).floor();
    if is_equal_approx(result, max) {
        return min;
    }
    result
}

pub fn fposmod(x: f64, y: f64) -> f64 {
    let mut v = x % y;
    if (v < 0.0 && y > 0.0) || (v > 0.0 && y < 0.0) {
        v += y;
    }
    v + 0.0
}

pub fn lunar_phase(minute: f64) -> f64 {
    if !minute.is_finite() {
        return 0.0;
    }
    fposmod(minute, 42480.0) / 42480.0
}

pub fn tide_height(minute: i64) -> f64 {
    let amplitude = TIDE_AMPLITUDE_M - 0.02 * (PI * lunar_phase(minute as f64)).sin().powf(2.0);
    amplitude * (TAU * (minute.rem_euclid(720) as f64) / TIDE_PERIOD_MIN).sin()
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Kind {
    Dry,
    Ocean,
    Lake,
    River,
    Wetland,
}

/// waterways 사전에서 빌려 온 격자. 높이 말고는 바뀌지 않는다.
#[derive(Clone, Copy, Default)]
pub struct Masks<'a> {
    pub ocean: &'a [u8],
    pub coast: &'a [u8],
    pub lake: &'a [u8],
    pub river: &'a [u8],
    pub wetland: &'a [u8],
    pub river_surface: &'a [f32],
    pub flow_len: usize,
    pub intertidal: Option<&'a [u8]>,
}

#[derive(Clone, Copy, Default)]
pub struct Water<'a> {
    pub size: Option<i64>,
    pub cell_size: Option<f64>,
    pub heights: Option<&'a [f32]>,
    /// water_at_cell 이 요구하는 열쇠가 다 있을 때만
    pub masks: Option<Masks<'a>>,
    /// 새 물(Water.unified): 칸마다 모서리 넷의 (고인 높이, 땅이 막는 높이, 땅, 표지). world/water.gd corner_field 와 같다
    pub corners: Option<&'a [f32]>,
    /// 새 물: 칸 가운데의 보이는 땅 높이(wander.gd cell_floors). 없으면 heights
    pub floor: Option<&'a [f64]>,
}

#[derive(Clone, Copy)]
pub struct Sample {
    pub kind: Kind,
    pub surface: f64,
    pub depth: f64,
}

pub const WET_M: f64 = 0.1;
pub const FISH_M: f64 = 0.12;
const NO_WATER: f64 = -1_000_000_000.0;

const NOTHING: Sample = Sample { kind: Kind::Dry, surface: 0.0, depth: 0.0 };

fn flag(a: &[u8], i: usize) -> bool {
    a.get(i).copied() == Some(1)
}

impl Water<'_> {
    /// 칸 안 (fx, fz) 자리의 그려지는 물낯. 물 몸이 없으면 NO_WATER (Water.surface_at 과 같은 두 삼각형)
    fn drawn(&self, corners: &[f32], id: usize, fx: f64, fz: f64, minute: i64, rain: f64) -> f64 {
        let Some(c) = corners.get(id * 16..id * 16 + 16) else {
            return NO_WATER;
        };
        if c[3] == 0.0 {
            return NO_WATER;
        }
        let rain = if rain.is_finite() { maxf(0.0, rain) } else { 0.0 };
        let (tide, wet) = (tide_height(minute), 0.25 + clampf(rain * 0.015, 0.0, 0.35));
        let level = |i: usize| {
            let p = &c[i * 4..i * 4 + 4];
            let flags = p[3] as i64;
            let mut y = f64::from(p[0]);
            if flags & 1 != 0 {
                y = maxf(y, tide);
            }
            if flags & 2 != 0 {
                y = maxf(y, wet);
            }
            if y > f64::from(p[1]) {
                f64::from(p[1])
            } else {
                y
            }
        };
        let (a, far) = (level(0), level(2));
        if fx >= fz {
            let b = level(1);
            a + (b - a) * fx + (far - b) * fz
        } else {
            let d = level(3);
            a + (far - d) * fx + (d - a) * fz
        }
    }

    pub fn at_cell(&self, cell_id: i64, minute: i64, rain: f64) -> Sample {
        let (Some(n), Some(heights), Some(m)) = (self.size, self.heights, self.masks) else {
            return NOTHING;
        };
        if cell_id < 0 || cell_id >= n.saturating_mul(n) {
            return NOTHING;
        }
        let id = cell_id as usize;
        let lens = [heights.len(), m.ocean.len(), m.coast.len(), m.lake.len(), m.river.len(), m.wetland.len(), m.river_surface.len(), m.flow_len];
        if lens.iter().any(|&l| id >= l) {
            return NOTHING;
        }
        let h = f64::from(heights[id]);
        let tide = tide_height(minute);
        let mut rain = maxf(0.0, rain);
        if !rain.is_finite() {
            rain = 0.0;
        }
        let dry = Sample { kind: Kind::Dry, surface: h, depth: 0.0 };
        let wet = |kind: Kind, surface: f64| Sample { kind, surface, depth: surface - h };
        if let Some(corners) = self.corners {
            let y = self.drawn(corners, id, 0.5, 0.5, minute, rain);
            let h = self.floor.and_then(|f| f.get(id).copied()).unwrap_or(h);
            let kind = if flag(m.lake, id) {
                Kind::Lake
            } else if flag(m.river, id) {
                Kind::River
            } else if flag(m.wetland, id) {
                Kind::Wetland
            } else {
                Kind::Ocean
            };
            return if y > h { Sample { kind, surface: y, depth: y - h } } else { Sample { kind: Kind::Dry, surface: h, depth: 0.0 } };
        }
        if flag(m.ocean, id) {
            return if tide > h { wet(Kind::Ocean, tide) } else { dry };
        }
        if flag(m.lake, id) {
            let s = f64::from(m.river_surface[id]);
            return if s > h { wet(Kind::Lake, s) } else { dry };
        }
        if flag(m.river, id) {
            let s = f64::from(m.river_surface[id]);
            return if s > h { wet(Kind::River, s) } else { dry };
        }
        if flag(m.coast, id) && tide > h {
            return wet(Kind::Ocean, tide);
        }
        if flag(m.wetland, id) {
            let s = 0.25 + clampf(rain * 0.015, 0.0, 0.35);
            return if s > h { wet(Kind::Wetland, s) } else { dry };
        }
        if m.intertidal.is_some_and(|a| flag(a, id)) && tide > h {
            return wet(Kind::Ocean, tide);
        }
        dry
    }

    /// wander.gd 의 water_level
    pub fn level(&self, pos: V2, minute: i64, rain: f64) -> f64 {
        let cs = self.cell_size.unwrap_or(16.0);
        let n = self.size.unwrap_or(128);
        let half = n as f64 * cs * 0.5;
        let gx = ((f64::from(pos.x) + half) / cs).floor() as i64;
        let gy = ((f64::from(pos.y) + half) / cs).floor() as i64;
        let tide = tide_height(minute);
        if gx < 0 || gy < 0 || gx >= n || gy >= n {
            return tide;
        }
        let Some(m) = self.masks else {
            return NO_WATER;
        };
        let id = (gy * n + gx) as usize;
        if let Some(corners) = self.corners {
            let fx = (f64::from(pos.x) + half) / cs - gx as f64;
            let fz = (f64::from(pos.y) + half) / cs - gy as f64;
            return self.drawn(corners, id, fx, fz, minute, rain);
        }
        if flag(m.ocean, id) {
            return tide;
        }
        if flag(m.lake, id) || flag(m.river, id) {
            return m.river_surface.get(id).map_or(NO_WATER, |&s| f64::from(s));
        }
        let mut salt = false;
        for y in gy - 1..=gy + 1 {
            for x in gx - 1..=gx + 1 {
                if x < 0 || y < 0 || x >= n || y >= n {
                    continue;
                }
                let k = (y * n + x) as usize;
                salt |= flag(m.ocean, k) || flag(m.coast, k) || m.intertidal.is_some_and(|a| flag(a, k));
            }
        }
        if flag(m.wetland, id) {
            let mut rain = maxf(0.0, rain);
            if !rain.is_finite() {
                rain = 0.0;
            }
            let wet = 0.25 + clampf(rain * 0.015, 0.0, 0.35);
            return if salt { maxf(wet, tide) } else { wet };
        }
        if salt {
            tide
        } else {
            NO_WATER
        }
    }

    /// Water.water_at
    pub fn at(&self, pos: V2, minute: i64, rain: f64) -> Sample {
        let cs = self.cell_size.unwrap_or(16.0);
        let n = self.size.unwrap_or(128);
        let half = n as f64 * cs * 0.5;
        let gx = ((f64::from(pos.x) + half) / cs).floor() as i64;
        let gy = ((f64::from(pos.y) + half) / cs).floor() as i64;
        if gx < 0 || gy < 0 || gx >= n || gy >= n {
            let tide = tide_height(minute);
            return Sample { kind: Kind::Ocean, surface: tide, depth: maxf(0.0, tide + 26.0) };
        }
        self.at_cell(gy * n + gx, minute, rain)
    }
}

/// wander.gd 의 _bilinear_fast. heights 가 비었거나 모자라면 0
pub fn bilinear(arr: &[f32], n: i64, cs: f64, pos: V2) -> f64 {
    if arr.is_empty() || n <= 0 {
        return 0.0;
    }
    let top = (n - 1) as f64;
    let fx = clampf((f64::from(pos.x) + 1024.0) / cs, 0.0, top);
    let fy = clampf((f64::from(pos.y) + 1024.0) / cs, 0.0, top);
    if fx.is_nan() || fy.is_nan() {
        return 0.0;
    }
    let x0 = (fx.floor() as i64).min(n - 1);
    let y0 = (fy.floor() as i64).min(n - 1);
    let x1 = (x0 + 1).min(n - 1);
    let y1 = (y0 + 1).min(n - 1);
    let tx = fx - x0 as f64;
    let ty = fy - y0 as f64;
    let get = |x: i64, y: i64| f64::from(arr.get((y * n + x) as usize).copied().unwrap_or(0.0));
    let (a, b, c, d) = (get(x0, y0), get(x1, y0), get(x0, y1), get(x1, y1));
    (a * (1.0 - tx) + b * tx) * (1.0 - ty) + (c * (1.0 - tx) + d * tx) * ty
}

pub fn slope(arr: &[f32], n: i64, cs: f64, pos: V2) -> f64 {
    let gy = bilinear(arr, n, cs, pos);
    let dx = (bilinear(arr, n, cs, pos.add(V2 { x: 16.0, y: 0.0 })) - gy) / 16.0;
    let dz = (bilinear(arr, n, cs, pos.add(V2 { x: 0.0, y: 16.0 })) - gy) / 16.0;
    (dx * dx + dz * dz).sqrt()
}

#[derive(Clone, Copy, PartialEq, Eq, Debug, Default)]
pub enum Loco {
    #[default]
    Land,
    Air,
    Water,
    Amphibious,
}

/// 한 프레임의 땅과 물. cache 는 칸마다 (수면, 깊이)를 f32 로 둔다(GDScript 의 Vector3 와 같다)
pub struct Ground<'a> {
    pub water: Water<'a>,
    pub heights: &'a [f32],
    pub n: i64,
    pub cs: f64,
    pub half: f64,
    pub minute: i64,
    pub rain: f64,
    pub cache: &'a mut Vec<Option<(f32, f32)>>,
    /// 보이는 땅 높이 (world.height_at). 없으면 옛 칸 수심으로 잰다
    pub feet: Option<&'a Callable>,
    /// 보이는 땅의 4m 꼭짓점 높이
    pub corners: Option<&'a std::cell::RefCell<std::collections::HashMap<i64, f64>>>,
    /// 지금 옮기는 동물이 물을 피하는 땅 동물인가
    pub dry: bool,
    /// world/water.gd fish_cells: 2 인 칸은 바다라 민물고기가 못 든다
    pub fish: Option<&'a [u8]>,
}

impl Ground<'_> {
    pub fn cell_of(&self, pos: V2) -> (i64, i64) {
        let gx = ((f64::from(pos.x) + self.half) / self.cs).floor();
        let gy = ((f64::from(pos.y) + self.half) / self.cs).floor();
        if !gx.is_finite() || !gy.is_finite() {
            return (-1, -1);
        }
        (gx as i64, gy as i64)
    }

    pub fn cell_center(&self, x: i64, y: i64) -> V2 {
        V2::of((x as f64 + 0.5) * self.cs - self.half, (y as f64 + 0.5) * self.cs - self.half)
    }

    /// (수면 높이, 깊이)
    pub fn sample(&mut self, pos: V2) -> (f32, f32) {
        let (gx, gy) = self.cell_of(pos);
        if gx < 0 || gy < 0 || gx >= self.n || gy >= self.n {
            return (0.0, 0.0);
        }
        let id = (gy * self.n + gx) as usize;
        if let Some(Some(v)) = self.cache.get(id) {
            return *v;
        }
        let w = self.water.at_cell(id as i64, self.minute, self.rain);
        let surface = if w.surface.is_finite() { w.surface } else { 0.0 };
        let depth = if w.depth.is_finite() { w.depth } else { 0.0 };
        let v = (surface as f32, maxf(0.0, depth) as f32);
        // 격자가 터무니없이 크면 담아 두지 않는다
        if id < 1 << 22 {
            if id >= self.cache.len() {
                self.cache.resize(id + 1, None);
            }
            self.cache[id] = Some(v);
        }
        v
    }

    pub fn depth(&mut self, pos: V2) -> f64 {
        f64::from(self.sample(pos).1)
    }

    /// 물을 보이는 땅에서 재는 동물인가
    pub fn walks_dry(&self) -> bool {
        self.dry && self.feet.is_some()
    }

    fn corner(&self, feet: &Callable, ix: i64, iz: i64) -> f64 {
        let key = iz * 100_000 + ix;
        if let Some(h) = self.corners.and_then(|c| c.borrow().get(&key).copied()) {
            return h;
        }
        let at = Vector2::new((ix as f64 * 4.0 - 1024.0) as f32, (iz as f64 * 4.0 - 1024.0) as f32);
        let h = feet.call(&[at.to_variant()]).try_to::<f64>().unwrap_or(0.0);
        if let Some(c) = self.corners {
            c.borrow_mut().insert(key, h);
        }
        h
    }

    /// wander.gd 의 _feet
    fn visible(&self, feet: &Callable, pos: V2) -> f64 {
        let gx = clampf((f64::from(pos.x) + 1024.0) / 4.0, 0.0, 512.0);
        let gz = clampf((f64::from(pos.y) + 1024.0) / 4.0, 0.0, 512.0);
        let ix = (gx as i64).min(511);
        let iz = (gz as i64).min(511);
        let fx = gx - ix as f64;
        let fz = gz - iz as f64;
        let b = self.corner(feet, ix + 1, iz);
        let c = self.corner(feet, ix, iz + 1);
        if fx + fz <= 1.0 {
            let a = self.corner(feet, ix, iz);
            return a + (b - a) * fx + (c - a) * fz;
        }
        let d = self.corner(feet, ix + 1, iz + 1);
        d + (c - d) * (1.0 - fx) + (b - d) * (1.0 - fz)
    }

    /// wander.gd 의 _depth_at
    pub fn true_depth(&self, pos: V2) -> f64 {
        let Some(feet) = self.feet else {
            return 0.0;
        };
        let level = self.water.level(pos, self.minute, self.rain);
        if level <= NO_WATER {
            return 0.0;
        }
        maxf(0.0, level - self.visible(feet, pos))
    }

    /// wander.gd 의 _shallow_dir
    pub fn shallow_dir(&self, pos: V2, home: V2) -> V2 {
        let mut low_dir = V2::ZERO;
        let mut low = self.true_depth(pos);
        for radius in [2.0, 6.0, 16.0, 48.0] {
            let mut best = V2::ZERO;
            let mut best_home = f64::INFINITY;
            for k in 0..8 {
                let dir = V2::from_angle(f64::from(k) * std::f64::consts::TAU / 8.0);
                let at = pos.add(dir.mul(radius));
                if self.slope(at) > MAX_CLIFF_SLOPE {
                    continue;
                }
                let depth = self.true_depth(at);
                if depth <= WET_M && at.dist(home) < best_home {
                    best_home = at.dist(home);
                    best = dir;
                }
                if depth < low {
                    low = depth;
                    low_dir = dir;
                }
            }
            if best != V2::ZERO {
                return best;
            }
        }
        if low_dir != V2::ZERO {
            return low_dir;
        }
        home.sub(pos).normalized()
    }

    pub fn height(&self, pos: V2) -> f64 {
        bilinear(self.heights, self.n, self.cs, pos)
    }

    pub fn slope(&self, pos: V2) -> f64 {
        slope(self.heights, self.n, self.cs, pos)
    }

    pub fn forbidden(&mut self, pos: V2, loco: Loco) -> bool {
        match loco {
            Loco::Air => false,
            Loco::Water if self.sea(pos) => true,
            Loco::Water if self.feet.is_some() => self.true_depth(pos) <= FISH_M,
            Loco::Water => self.depth(pos) <= 0.15,
            _ => {
                if self.slope(pos) > MAX_CLIFF_SLOPE {
                    return true;
                }
                if loco == Loco::Land && self.walks_dry() {
                    return self.true_depth(pos) > WET_M;
                }
                loco == Loco::Land && self.depth(pos) > 0.2
            }
        }
    }

    pub fn snap_y(&mut self, pos: V2, flight_y: f64, loco: Loco) -> f64 {
        let gy = self.height(pos);
        let (sx, sd) = self.sample(pos);
        let (sy, depth) = (f64::from(sx), f64::from(sd));
        match loco {
            // 뭍 동물은 그려지는 땅(4m 삼각형)에 선다
            Loco::Land if self.feet.is_some() => self.feet.map_or(gy, |f| self.visible(f, pos)),
            Loco::Air if depth > 0.0 => maxf(gy, sy) + flight_y,
            Loco::Air => gy + flight_y,
            Loco::Water if self.feet.is_some() => {
                let level = self.water.level(pos, self.minute, self.rain);
                let bed = self.feet.map_or(gy, |f| self.visible(f, pos));
                if level <= NO_WATER {
                    bed
                } else if level - bed <= FISH_M {
                    minf(level - 0.02, bed)
                } else if level - 0.05 >= bed + 0.08 {
                    bed + 0.08
                } else {
                    level - 0.02
                }
            }
            Loco::Water => {
                if depth <= 0.15 {
                    gy
                } else if sy - 0.05 >= gy + 0.08 {
                    gy + 0.08
                } else {
                    sy - 0.02
                }
            }
            Loco::Amphibious if depth > 0.2 => sy - 0.02,
            _ => gy,
        }
    }

    pub fn escape_land(&mut self, pos: V2, distance: f64) -> V2 {
        if distance <= 0.0 {
            return pos;
        }
        let cur_depth = self.depth(pos);
        let cur_slope = self.slope(pos);
        let cur_excess = maxf(0.0, cur_depth - 0.2) + maxf(0.0, cur_slope - MAX_CLIFF_SLOPE);
        if cur_excess <= 0.0 {
            return pos;
        }
        let depth_limit = maxf(cur_depth, 0.2);
        let slope_limit = maxf(cur_slope, MAX_CLIFF_SLOPE);
        let mut best_dir = V2::ZERO;
        let mut best_excess = cur_excess;
        for dir in [V2 { x: 1.0, y: 0.0 }, V2 { x: -1.0, y: 0.0 }, V2 { x: 0.0, y: 1.0 }, V2 { x: 0.0, y: -1.0 }] {
            let half_pt = pos.add(dir.mul(self.cs * 0.5));
            let full_pt = pos.add(dir.mul(self.cs));
            if self.depth(half_pt) > depth_limit || self.slope(half_pt) > slope_limit {
                continue;
            }
            if self.depth(full_pt) > depth_limit || self.slope(full_pt) > slope_limit {
                continue;
            }
            let dest = pos.add(dir.mul(distance));
            if self.depth(dest) > depth_limit || self.slope(dest) > slope_limit {
                continue;
            }
            let half_excess = maxf(0.0, self.depth(half_pt) - 0.2) + maxf(0.0, self.slope(half_pt) - MAX_CLIFF_SLOPE);
            let full_excess = maxf(0.0, self.depth(full_pt) - 0.2) + maxf(0.0, self.slope(full_pt) - MAX_CLIFF_SLOPE);
            let probe = minf(half_excess, full_excess);
            if probe < cur_excess && probe < best_excess {
                best_excess = probe;
                best_dir = dir;
            }
        }
        if best_dir == V2::ZERO {
            return pos;
        }
        pos.add(best_dir.mul(distance))
    }

    /// wander.gd 의 _sea: 지도 밖도 바다다
    pub fn sea(&self, pos: V2) -> bool {
        let Some(mask) = self.fish.filter(|m| !m.is_empty()) else {
            return false;
        };
        let (gx, gy) = self.cell_of(pos);
        gx < 0 || gy < 0 || gx >= self.n || gy >= self.n || mask.get((gy * self.n + gx) as usize) == Some(&2)
    }

    /// wander.gd 의 _deeper
    pub fn deeper(&self, pos: V2, distance: f64) -> V2 {
        for radius in [4.0, 8.0, 16.0, 24.0, 32.0, 48.0, 64.0] {
            let mut best = V2::ZERO;
            let mut deepest = FISH_M;
            for i in 0..16 {
                let dir = V2::from_angle(f64::from(i) * std::f64::consts::TAU / 16.0);
                let at = pos.add(dir.mul(radius));
                let depth = if self.sea(at) { 0.0 } else { self.true_depth(at) };
                if depth > deepest {
                    deepest = depth;
                    best = dir;
                }
            }
            if best != V2::ZERO {
                return pos.add(best.mul(distance));
            }
        }
        pos
    }

    pub fn escape_open(&mut self, pos: V2, loco: Loco, distance: f64) -> V2 {
        if distance <= 0.0 {
            return pos;
        }
        let (gx, gy) = self.cell_of(pos);
        let mut best_center = V2::ZERO;
        let mut best_dist = -1.0;
        for dx in -1..2 {
            for dy in -1..2 {
                if dx == 0 && dy == 0 {
                    continue;
                }
                let (nx, ny) = (gx.saturating_add(dx), gy.saturating_add(dy));
                if nx < 0 || ny < 0 || nx >= self.n || ny >= self.n {
                    continue;
                }
                let center = self.cell_center(nx, ny);
                if self.forbidden(center, loco) {
                    continue;
                }
                let dist = pos.dist(center);
                if best_dist < 0.0 || dist < best_dist {
                    best_dist = dist;
                    best_center = center;
                }
            }
        }
        if best_dist < 0.0 {
            return pos;
        }
        if best_dist <= distance {
            return best_center;
        }
        pos.add(best_center.sub(pos).mul(distance / best_dist))
    }
}

/// 물가 종이 쓰는 지도: 칸마다 가장 가까운 물가 땅 칸과 그 곁 물 칸
#[derive(Default)]
pub struct Shore {
    pub of: Vec<i32>,
    pub wet: Vec<i32>,
}

impl Shore {
    pub const MAX_SIDE: i64 = 1024;

    pub fn build(&mut self, water: &Water, heights: &[f32], n: i64, cs: f64, half: f64) {
        let n = n.clamp(0, Self::MAX_SIDE);
        let total = (n * n) as usize;
        self.of.clear();
        self.of.resize(total, -1);
        self.wet.clear();
        self.wet.resize(total, -1);
        let mut wet = vec![false; total];
        let mut deep = vec![false; total];
        for id in 0..total {
            let w = water.at_cell(id as i64, 720, 0.0);
            wet[id] = w.depth > 0.05 && matches!(w.kind, Kind::Lake | Kind::River | Kind::Wetland);
            deep[id] = w.depth > 0.2;
        }
        let mut queue: Vec<usize> = Vec::new();
        for id in 0..total {
            let (cx, cy) = (id as i64 % n, id as i64 / n);
            let center = V2::of((cx as f64 + 0.5) * cs - half, (cy as f64 + 0.5) * cs - half);
            if deep[id] || slope(heights, n, cs, center) > MAX_CLIFF_SLOPE {
                continue;
            }
            for dy in -1..=1 {
                for dx in -1..=1 {
                    let (x, y) = (cx + dx, cy + dy);
                    if self.of[id] < 0 && x >= 0 && y >= 0 && x < n && y < n && wet[(y * n + x) as usize] {
                        self.of[id] = id as i32;
                        self.wet[id] = (y * n + x) as i32;
                        queue.push(id);
                    }
                }
            }
        }
        let mut at = 0;
        while at < queue.len() {
            let id = queue[at] as i64;
            at += 1;
            for near in [id - 1, id + 1, id - n, id + n] {
                if near < 0 || near >= n * n || self.of[near as usize] >= 0 || (near % n - id % n).abs() > 1 {
                    continue;
                }
                self.of[near as usize] = self.of[id as usize];
                self.wet[near as usize] = self.wet[id as usize];
                queue.push(near as usize);
            }
        }
    }

    /// (물가 땅, 그 곁 물). 물이 없는 지형이면 None
    pub fn near(&self, at: V2, n: i64, cs: f64, half: f64) -> Option<(V2, V2)> {
        let top = (n - 1).max(0);
        let x = (((f64::from(at.x) + half) / cs).floor() as i64).clamp(0, top);
        let y = (((f64::from(at.y) + half) / cs).floor() as i64).clamp(0, top);
        let id = (y * n + x) as usize;
        let (of, wet) = (*self.of.get(id)?, *self.wet.get(id)?);
        if of < 0 || wet < 0 {
            return None;
        }
        let center = |c: i32| {
            let c = i64::from(c);
            V2::of(((c % n) as f64 + 0.5) * cs - half, ((c / n) as f64 + 0.5) * cs - half)
        };
        Some((center(of), center(wet)))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn gdscript_math() {
        assert_eq!(wrapf(PI, -PI, PI), -PI);
        assert!((wrapf(3.0 * PI + 0.25, -PI, PI) - (-PI + 0.25)).abs() < 1e-12);
        assert_eq!(fposmod(-1.0, 4.0), 3.0);
        assert_eq!(clampf(5.0, -1.0, 1.0), 1.0);
        assert!(clampf(f64::NAN, -1.0, 1.0).is_nan());
        assert_eq!(minf(f64::NAN, 100.0), 100.0);
    }

    #[test]
    fn nan_and_range_do_not_panic() {
        let h = vec![1.0f32; 16];
        assert_eq!(bilinear(&h, 4, 16.0, V2 { x: f32::NAN, y: 0.0 }), 0.0);
        assert_eq!(bilinear(&[], 4, 16.0, V2::ZERO), 0.0);
        // 높이가 모자라면 없는 칸은 0
        assert!(bilinear(&h[..3], 4, 16.0, V2 { x: 5000.0, y: 5000.0 }).abs() < 1e-9);
        let mut cache = Vec::new();
        let mut g = Ground { water: Water::default(), heights: &h, n: 4, cs: 16.0, half: 32.0, minute: 0, rain: 0.0, cache: &mut cache, feet: None, corners: None, dry: false, fish: None };
        let bad = V2 { x: f32::NAN, y: f32::INFINITY };
        assert_eq!(g.sample(bad), (0.0, 0.0));
        g.forbidden(bad, Loco::Land);
        g.escape_open(bad, Loco::Water, 1.0);
        g.escape_land(V2::INF, 1.0);
        Shore::default().near(bad, 4, 16.0, 32.0);
    }

    #[test]
    fn water_kinds() {
        let n = 2i64;
        let heights = [-1.0f32, 0.0, 0.1, 5.0];
        let ocean = [0u8, 0, 0, 0];
        let lake = [1u8, 0, 0, 0];
        let none = [0u8; 4];
        let wetland = [0u8, 1, 0, 0];
        let surf = [0.5f32; 4];
        let masks = Masks { ocean: &ocean, coast: &none, lake: &lake, river: &none, wetland: &wetland, river_surface: &surf, flow_len: 4, intertidal: None };
        let w = Water { size: Some(n), cell_size: Some(16.0), heights: Some(&heights), masks: Some(masks), corners: None, floor: None };
        let lake_cell = w.at_cell(0, 0, 0.0);
        assert_eq!(lake_cell.kind, Kind::Lake);
        assert_eq!(lake_cell.depth, 1.5);
        assert_eq!(w.at_cell(1, 0, 0.0).surface, 0.25);
        assert_eq!(w.at_cell(1, 0, 10.0).surface, 0.25 + 0.15);
        assert_eq!(w.at_cell(3, 0, 0.0).kind, Kind::Dry);
        assert_eq!(w.at_cell(4, 0, 0.0).surface, 0.0);
        assert_eq!(w.at_cell(-1, 0, 0.0).surface, 0.0);
    }

    #[test]
    fn shore_points_at_water() {
        let n = 4i64;
        let heights = [0.0f32; 16];
        let mut lake = [0u8; 16];
        lake[0] = 1;
        let none = [0u8; 16];
        let surf = [1.0f32; 16];
        let masks = Masks { ocean: &none, coast: &none, lake: &lake, river: &none, wetland: &none, river_surface: &surf, flow_len: 16, intertidal: None };
        let w = Water { size: Some(n), cell_size: Some(16.0), heights: Some(&heights), masks: Some(masks), corners: None, floor: None };
        let mut s = Shore::default();
        s.build(&w, &heights, n, 16.0, 32.0);
        let (land, wet) = s.near(V2 { x: 30.0, y: 30.0 }, n, 16.0, 32.0).expect("물가");
        assert_eq!(wet, V2 { x: -24.0, y: -24.0 });
        assert!(land.dist(wet) < 23.0 && land != wet);
    }
}
