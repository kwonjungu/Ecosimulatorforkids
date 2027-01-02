//! 비온섬 동물 계산(ecology/wander.gd, animal_stepper.gd, agents.gd 의 decide)의 Rust 판.
//! GDScript 판이 정답지다. 고칠 때는 두 쪽을 함께 고치고 hidden/PATCH_animals_native.gd 를 돌린다.
//! 노드와 장면은 만지지 않는다. 난수와 hash 는 엔진의 것을 부른다.
mod core;
mod eco;
mod far;
mod life;
mod mammals;
mod otter;
mod mind;
mod place;
mod cluster;
mod region;
mod shore;
mod mushroom;
mod lawn;
mod summit;
mod sumac;
mod upo;

use crate::core::{clampf, fposmod, maxf, minf, wrapf, Ground, Loco, Masks, Shore, Water, V2, WET_M};
use godot::classes::RandomNumberGenerator;
use godot::prelude::*;
use std::collections::{HashMap, HashSet};
use std::f64::consts::{PI, TAU};
use std::sync::atomic::{AtomicI64, Ordering};
use std::time::Instant;

struct BionExt;

// 엔진이 DLL 을 읽는 문. 이 파일의 unsafe 는 이것 하나뿐이다
#[gdextension]
unsafe impl ExtensionLibrary for BionExt {}

const PREDATOR_THREAT_RANGE_M: f64 = 22.0;
const HUNGER_THRESHOLD: f64 = 0.4;

/// 사전 열쇠. 부를 때마다 글을 만들지 않게 한 번만 만든다. GDScript 와 같이 String 으로 넣는다.
macro_rules! keys {
    ($($name:ident = $text:literal),* $(,)?) => {
        struct Keys { $($name: Variant),* }
        impl Keys { fn new() -> Self { Keys { $($name: GString::from($text).to_variant()),* } } }
    };
}
keys!(
    k_action = "action",
    active_hours = "active_hours",
    active_prev = "active_prev",
    alert = "alert",
    block_time = "block_time",
    detour = "detour",
    flee_left = "flee_left",
    mind = "mind",
    mind_age = "mind_age",
    mind_x = "mind_x",
    mind_y = "mind_y",
    want = "want",
    wary = "wary",
    back = "back",
    dash = "dash",
    bound = "bound",
    nose = "nose",
    danger = "danger",
    shy = "shy",
    agent_id = "agent_id",
    agents = "agents",
    amount = "amount",
    appetites = "appetites",
    ate = "ate",
    can_eat = "can_eat",
    catalog = "catalog",
    cell_size = "cell_size",
    coast_mask = "coast_mask",
    cover = "cover",
    hide = "hide",
    wet = "wet",
    decision = "decision",
    day = "day",
    delta = "delta",
    diet = "diet",
    diets = "diets",
    distance_to_target = "distance_to_target",
    flight_y = "flight_y",
    flow = "flow",
    fly = "fly",
    food_cache = "food_cache",
    food_minute = "food_minute",
    food_skip = "food_skip",
    food_sources = "food_sources",
    force_decide = "force_decide",
    heading = "heading",
    heights = "heights",
    home_cell_id = "home_cell_id",
    hop_clock = "hop_clock",
    hop_s = "hop_s",
    hunger = "hunger",
    id = "id",
    intertidal_mask = "intertidal_mask",
    kind = "kind",
    lake_mask = "lake_mask",
    loco = "loco",
    minute = "minute",
    moved_distance = "moved_distance",
    ocean_mask = "ocean_mask",
    phased = "phased",
    position = "position",
    position_3d = "position_3d",
    predator = "predator",
    prev_action = "prev_action",
    prey = "prey",
    rain = "rain_mm_h",
    retry_left = "retry_left",
    river_mask = "river_mask",
    river_surface = "river_surface",
    water_corners = "water_corners",
    water_floor = "water_floor",
    fish_mask = "fish_mask",
    run = "run",
    scheduled = "scheduled",
    shore = "shore",
    sit_s = "sit_s",
    size = "size",
    species_id = "species_id",
    speed_mps = "speed_mps",
    stopped = "stopped",
    stuck_time = "stuck_time",
    swim = "swim",
    target = "target",
    target_id = "target_id",
    timer = "timer",
    turn_dt = "turn_dt",
    turn_minute = "turn_minute",
    turn_still = "turn_still",
    turn_token = "turn_token",
    version = "version",
    walk = "walk",
    wander_target = "wander_target",
    wetland_mask = "wetland_mask",
    wp_idx = "wp_idx",
    y = "y",
);

fn num(v: &Variant) -> Option<f64> {
    match v.get_type() {
        VariantType::FLOAT => v.try_to::<f64>().ok(),
        VariantType::INT => v.try_to::<i64>().ok().map(|i| i as f64),
        VariantType::BOOL => v.try_to::<bool>().ok().map(|b| if b { 1.0 } else { 0.0 }),
        _ => None,
    }
}
fn int(v: &Variant) -> Option<i64> {
    match v.get_type() {
        VariantType::INT => v.try_to::<i64>().ok(),
        _ => num(v).map(|f| f as i64),
    }
}
fn dfloat(d: &VarDictionary, k: &Variant, fallback: f64) -> f64 {
    num(&d.get_or_nil(k)).unwrap_or(fallback)
}
fn dint(d: &VarDictionary, k: &Variant, fallback: i64) -> i64 {
    int(&d.get_or_nil(k)).unwrap_or(fallback)
}
/// Variant::booleanize 와 같다 (bool(x))
fn dbool(d: &VarDictionary, k: &Variant, fallback: bool) -> bool {
    d.get(k).map(|v| v.booleanize()).unwrap_or(fallback)
}
fn vec2(v: &Variant) -> Option<V2> {
    if v.get_type() != VariantType::VECTOR2 {
        return None;
    }
    v.try_to::<Vector2>().ok().map(|p| V2 { x: p.x, y: p.y })
}
fn gv(p: V2) -> Vector2 {
    Vector2::new(p.x, p.y)
}
fn dvec(d: &VarDictionary, k: &Variant) -> Option<V2> {
    vec2(&d.get_or_nil(k))
}
fn dict(v: &Variant) -> Option<VarDictionary> {
    if v.get_type() != VariantType::DICTIONARY {
        return None;
    }
    v.try_to::<VarDictionary>().ok()
}
fn ddict(d: &VarDictionary, k: &Variant) -> Option<VarDictionary> {
    dict(&d.get_or_nil(k))
}
fn dict_or_new(d: &VarDictionary, k: &Variant) -> VarDictionary {
    ddict(d, k).unwrap_or_default()
}
fn array(v: &Variant) -> Option<VarArray> {
    if v.get_type() != VariantType::ARRAY {
        return None;
    }
    v.try_to::<VarArray>().ok()
}
fn text(v: &Variant) -> GString {
    match v.get_type() {
        VariantType::STRING => v.try_to::<GString>().unwrap_or_default(),
        _ => v.stringify(),
    }
}
fn object(v: &Variant) -> Option<Gd<Object>> {
    if v.get_type() != VariantType::OBJECT {
        return None;
    }
    v.try_to::<Gd<Object>>().ok()
}

#[derive(Default)]
struct Profile {
    id: GString,
    loco: Loco,
    walk: f64,
    run: f64,
    fly: f64,
    swim: f64,
    flight_y: f64,
    predator: bool,
    prey: VarArray,
    active: Vec<(f64, f64)>,
    shore: bool,
    hop: Option<(f64, f64)>,
    wary: bool,
    shy: Option<[f64; 3]>,
    cover: bool,
    /// 덤불 뒤에 숨는 종(토끼): 얼어붙고, 알아채면 물을 피하고, 훅에 -1-aid 를 넘긴다
    hide: bool,
    /// 아래 넷은 0 이면 옛 동작 그대로
    back: f64,
    dash: f64,
    bound: f64,
    nose: f64,
    danger: f64,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Act {
    Rest,
    Wander,
    Graze,
    Chase,
    Flee,
    Return,
    Other,
}

struct Actions {
    rest: Variant,
    wander: Variant,
    graze: Variant,
    chase: Variant,
    flee: Variant,
    ret: Variant,
    squirrel: Variant,
}
impl Actions {
    fn new() -> Self {
        let s = |t: &str| GString::from(t).to_variant();
        Actions { rest: s("REST"), wander: s("WANDER"), graze: s("GRAZE"), chase: s("CHASE"), flee: s("FLEE"), ret: s("RETURN"), squirrel: s("A06") }
    }
    fn of(&self, v: &Variant) -> Act {
        for (name, act) in
            [(&self.wander, Act::Wander), (&self.rest, Act::Rest), (&self.graze, Act::Graze), (&self.chase, Act::Chase), (&self.flee, Act::Flee), (&self.ret, Act::Return)]
        {
            if v == name {
                return act;
            }
        }
        Act::Other
    }
    fn name(&self, a: Act) -> &Variant {
        match a {
            Act::Rest => &self.rest,
            Act::Graze => &self.graze,
            Act::Chase => &self.chase,
            Act::Flee => &self.flee,
            Act::Return => &self.ret,
            Act::Wander | Act::Other => &self.wander,
        }
    }
}

struct Decision {
    dict: VarDictionary,
    action: Variant,
    act: Act,
    target: Option<V2>,
    target_id: Variant,
}

impl Decision {
    fn read(d: VarDictionary, k: &Keys, a: &Actions) -> Decision {
        let action = d.get(&k.k_action).map(|v| text(&v).to_variant()).unwrap_or_else(|| a.wander.clone());
        Decision { act: a.of(&action), action, target: dvec(&d, &k.target), target_id: d.get(&k.target_id).unwrap_or_default(), dict: d }
    }
}

/// wander.gd 의 _runtime 한 항목. None 은 사전에 그 열쇠가 없다는 뜻이다.
#[derive(Default)]
struct Rt {
    /// 밖에서 들어온 사전(저장 파일, 시험). 모르는 열쇠와 순서를 지키려고 둔다
    base: Option<VarDictionary>,
    fresh: bool,
    timer: Option<f64>,
    heading: Option<f64>,
    speed: Option<f64>,
    decision: Option<Decision>,
    wander_target: Option<Variant>,
    wp_idx: Option<i64>,
    retry_left: Option<f64>,
    stopped: Option<bool>,
    active_prev: Option<bool>,
    force_decide: Option<bool>,
    prev_action: Option<Variant>,
    stuck_time: Option<f64>,
    food_skip: Option<Variant>,
    scheduled: Option<bool>,
    phased: Option<bool>,
    hop_clock: Option<f64>,
    mind: Option<mind::Mind>,
}

impl Rt {
    fn new(pos: V2, k: &Keys, a: &Actions) -> Rt {
        Rt {
            fresh: true,
            timer: Some(0.0),
            heading: Some(0.0),
            speed: Some(0.0),
            decision: Some(Decision::read(VarDictionary::new(), k, a)),
            wander_target: Some(gv(pos.add(V2 { x: 30.0, y: 0.0 })).to_variant()),
            wp_idx: Some(0),
            retry_left: Some(0.0),
            stopped: Some(false),
            active_prev: Some(true),
            force_decide: Some(false),
            prev_action: Some(GString::new().to_variant()),
            stuck_time: Some(0.0),
            food_skip: Some(VarArray::new().to_variant()),
            ..Rt::default()
        }
    }

    fn import(d: VarDictionary, k: &Keys, a: &Actions) -> Rt {
        let f = |key: &Variant| d.get(key).and_then(|v| num(&v));
        let i = |key: &Variant| d.get(key).and_then(|v| int(&v));
        let b = |key: &Variant| d.get(key).map(|v| v.booleanize());
        Rt {
            fresh: false,
            timer: f(&k.timer),
            heading: f(&k.heading),
            speed: f(&k.speed_mps),
            decision: ddict(&d, &k.decision).map(|x| Decision::read(x, k, a)),
            wander_target: d.get(&k.wander_target),
            wp_idx: i(&k.wp_idx),
            retry_left: f(&k.retry_left),
            stopped: b(&k.stopped),
            active_prev: b(&k.active_prev),
            force_decide: b(&k.force_decide),
            prev_action: d.get(&k.prev_action),
            stuck_time: f(&k.stuck_time),
            food_skip: d.get(&k.food_skip),
            scheduled: b(&k.scheduled),
            phased: b(&k.phased),
            hop_clock: f(&k.hop_clock),
            mind: mind::Mind::import(&d, k),
            base: Some(d),
        }
    }

    fn is_empty(&self) -> bool {
        !self.fresh && self.base.as_ref().is_some_and(|d| d.is_empty())
    }

    fn export(&self, k: &Keys) -> VarDictionary {
        let mut d = match &self.base {
            Some(base) => base.duplicate_shallow(),
            None => VarDictionary::new(),
        };
        macro_rules! put {
            ($field:ident, $key:ident) => {
                if let Some(v) = &self.$field {
                    d.set(&k.$key, &v.to_variant());
                }
            };
        }
        put!(timer, timer);
        put!(heading, heading);
        put!(speed, speed_mps);
        if let Some(x) = &self.decision {
            d.set(&k.decision, &x.dict.to_variant());
        }
        put!(wander_target, wander_target);
        put!(wp_idx, wp_idx);
        put!(retry_left, retry_left);
        put!(stopped, stopped);
        put!(active_prev, active_prev);
        put!(force_decide, force_decide);
        put!(prev_action, prev_action);
        put!(stuck_time, stuck_time);
        put!(food_skip, food_skip);
        put!(scheduled, scheduled);
        put!(phased, phased);
        // wander.gd 의 _set_hop: 뜀 시계가 알아챔보다 늦게 생기면 알아챔 열쇠를 뒤로 보낸다
        if self.hop_clock.is_some() && !d.contains_key(&k.hop_clock) && d.contains_key(&k.alert) {
            for key in [&k.alert, &k.mind_x, &k.mind_y, &k.mind_age, &k.flee_left, &k.detour, &k.block_time] {
                d.remove(key);
            }
        }
        put!(hop_clock, hop_clock);
        if let Some(m) = &self.mind {
            m.export(&mut d, k);
        }
        d
    }
}

/// 들어온 순서를 지키는 runtime 목록 (GDScript 사전과 같은 순서로 저장한다)
#[derive(Default)]
struct Runtime {
    rows: Vec<(i64, Rt)>,
    at: HashMap<i64, usize>,
}

impl Runtime {
    fn clear(&mut self) {
        self.rows.clear();
        self.at.clear();
    }
    fn put(&mut self, id: i64, rt: Rt) -> usize {
        if let Some(&i) = self.at.get(&id) {
            if let Some(row) = self.rows.get_mut(i) {
                row.1 = rt;
                return i;
            }
        }
        self.rows.push((id, rt));
        let i = self.rows.len() - 1;
        self.at.insert(id, i);
        i
    }
    fn keep(&mut self, seen: &HashSet<i64>) {
        if self.rows.iter().all(|r| seen.contains(&r.0)) {
            return;
        }
        self.rows.retain(|r| seen.contains(&r.0));
        self.at = self.rows.iter().enumerate().map(|(i, r)| (r.0, i)).collect();
    }
}

/// waterways 사전에서 꺼낸 배열. 배열은 참조만 늘고 복사되지 않는다
#[derive(Default)]
struct Ways {
    has_heights: bool,
    has_size: bool,
    size: Option<i64>,
    cell_size: Option<f64>,
    heights: PackedFloat32Array,
    masks: Option<WayMasks>,
    corners: Option<PackedFloat32Array>,
    floor: Option<PackedFloat64Array>,
    fish: Option<PackedByteArray>,
}

struct WayMasks {
    ocean: PackedByteArray,
    coast: PackedByteArray,
    lake: PackedByteArray,
    river: PackedByteArray,
    wetland: PackedByteArray,
    river_surface: PackedFloat32Array,
    flow_len: usize,
    intertidal: Option<PackedByteArray>,
}

impl Ways {
    fn read(d: &VarDictionary, k: &Keys) -> Ways {
        let bytes = |key: &Variant| d.get(key).and_then(|v| v.try_to::<PackedByteArray>().ok());
        let floats = |key: &Variant| d.get(key).and_then(|v| v.try_to::<PackedFloat32Array>().ok());
        let masks = (|| {
            if !d.contains_key(&k.size) || !d.contains_key(&k.heights) {
                return None;
            }
            Some(WayMasks {
                ocean: bytes(&k.ocean_mask)?,
                coast: bytes(&k.coast_mask)?,
                lake: bytes(&k.lake_mask)?,
                river: bytes(&k.river_mask)?,
                wetland: bytes(&k.wetland_mask)?,
                river_surface: floats(&k.river_surface)?,
                flow_len: d.get(&k.flow).and_then(|v| v.try_to::<PackedVector2Array>().ok())?.len(),
                intertidal: bytes(&k.intertidal_mask),
            })
        })();
        Ways {
            has_heights: d.contains_key(&k.heights),
            has_size: d.contains_key(&k.size),
            size: d.get(&k.size).and_then(|v| int(&v)),
            cell_size: d.get(&k.cell_size).and_then(|v| num(&v)),
            heights: floats(&k.heights).unwrap_or_default(),
            masks,
            corners: floats(&k.water_corners),
            floor: d.get(&k.water_floor).and_then(|v| v.try_to::<PackedFloat64Array>().ok()),
            fish: d.get(&k.fish_mask).and_then(|v| v.try_to::<PackedByteArray>().ok()),
        }
    }

    fn water(&self) -> Water<'_> {
        Water {
            size: self.size,
            cell_size: self.cell_size,
            heights: Some(self.heights.as_slice()),
            corners: self.corners.as_ref().map(|a| a.as_slice()),
            floor: self.floor.as_ref().map(|a| a.as_slice()),
            masks: self.masks.as_ref().map(|m| Masks {
                ocean: m.ocean.as_slice(),
                coast: m.coast.as_slice(),
                lake: m.lake.as_slice(),
                river: m.river.as_slice(),
                wetland: m.wetland.as_slice(),
                river_surface: m.river_surface.as_slice(),
                flow_len: m.flow_len,
                intertidal: m.intertidal.as_ref().map(|a| a.as_slice()),
            }),
        }
    }

    /// (n, cs, half): wander.step 의 _step_n, _step_cs, _step_half
    fn step_grid(&self) -> (i64, f64, f64) {
        let n = match self.size {
            Some(n) if n > 0 => n,
            _ => 128,
        };
        let cs = maxf(1.0, self.cell_size.filter(|c| c.is_finite()).unwrap_or(16.0));
        (n, cs, n as f64 * cs * 0.5)
    }
}

/// wander.step 에 들어오는 동물 하나. 값은 부르는 쪽이 한 번만 읽어 넘긴다. reuse 면 src 에 결과를 바로 적는다
struct Mover {
    src: VarDictionary,
    reuse: bool,
    id: i64,
    species: Option<usize>,
    pos: V2,
    turn_dt: f64,
    home_id: i64,
    hunger: f64,
    food: Option<VarArray>,
    /// hunger 나 food_sources 가 있다 (활동 시간을 따른다)
    scheduled: bool,
    /// 일과표가 먹기·쉬기를 원한다
    idle: bool,
}

/// 쉬는 동물 가운데 포식자
struct Hunter {
    pos: V2,
    id: i64,
    species: usize,
}

/// wander.step 의 결과 하나. 부르는 쪽이 사전을 다시 읽지 않게 값을 함께 돌려준다
struct Done {
    out: VarDictionary,
    id: i64,
    pos: V2,
    hunger: f64,
    /// action 이 REST 이고 속도가 0.01 이하
    resting: bool,
}

struct StepIn<'a> {
    ways: &'a Ways,
    minute: i64,
    weather: &'a VarDictionary,
    held_ids: &'a [i64],
    hunters: &'a [Hunter],
    sense: Option<mind::Sense>,
    seed: i64,
    hz: f64,
}

/// stepper 가 동물마다 기억하는 것. GDScript 판의 store["turn_wait"], store["turn_last"] 자리다
struct Turn {
    species: Option<usize>,
    squirrel: bool,
    /// 위 두 값을 만든 species_id. 번호를 다른 종이 다시 쓰면 새로 만든다
    species_value: Variant,
    wait: f64,
    /// 마지막으로 계산한 결과 사전과, 그때 쉬고 있었는지
    last: Option<(VarDictionary, bool)>,
    /// last 에 turn_still 표시를 이미 붙였다
    frozen: bool,
}

/// store 마다 다른 번호. 새 게임이나 불러오기로 store 가 바뀌면 Turn 을 버린다
static TOKEN: AtomicI64 = AtomicI64::new(1);

#[derive(GodotClass)]
#[class(base=RefCounted)]
struct BionAnimals {
    k: Keys,
    a: Actions,
    profiles: Vec<Profile>,
    /// 종 이름 Variant 의 hash -> profiles 자리
    by_name: HashMap<u32, usize>,
    runtime: Runtime,
    cache: Vec<Option<(f32, f32)>>,
    cache_key: Option<(i64, f64, i64, f64, f64, f64)>,
    shore: Shore,
    shore_key: Option<(i64, f64, usize, u32)>,
    shore_stale: bool,
    decides: i64,
    wander_usec: i64,
    turns: HashMap<i64, Turn>,
    token: i64,
    /// 보이는 땅 높이와 밤송꼬리 달아나기 (GDScript)
    ground: Option<Callable>,
    corners: std::cell::RefCell<HashMap<i64, f64>>,
    flee: Option<Callable>,
    base: Base<RefCounted>,
}

#[godot_api]
impl IRefCounted for BionAnimals {
    fn init(base: Base<RefCounted>) -> Self {
        BionAnimals {
            k: Keys::new(),
            a: Actions::new(),
            profiles: Vec::new(),
            by_name: HashMap::new(),
            runtime: Runtime::default(),
            cache: Vec::new(),
            cache_key: None,
            shore: Shore::default(),
            ground: None,
            corners: Default::default(),
            flee: None,
            shore_key: None,
            shore_stale: true,
            decides: 0,
            wander_usec: 0,
            turns: HashMap::new(),
            token: 0,
            base,
        }
    }
}

#[godot_api]
impl BionAnimals {
    /// wander.gd 의 SPECIES_PROFILES 를 그대로 받는다. 표는 GDScript 한 곳에만 있다
    #[func]
    fn configure(&mut self, profiles: VarDictionary) {
        let k = &self.k;
        self.profiles = profiles
            .keys_array()
            .iter_shared()
            .filter_map(|id| {
                let p = ddict(&profiles, &id)?;
                let loco = text(&p.get(&k.loco).unwrap_or_default()).to_string();
                Some(Profile {
                    id: text(&id),
                    loco: match loco.as_str() {
                        "air" => Loco::Air,
                        "water" => Loco::Water,
                        "amphibious" => Loco::Amphibious,
                        _ => Loco::Land,
                    },
                    walk: dfloat(&p, &k.walk, 0.0),
                    run: dfloat(&p, &k.run, 0.0),
                    fly: dfloat(&p, &k.fly, 0.0),
                    swim: dfloat(&p, &k.swim, 0.0),
                    flight_y: dfloat(&p, &k.flight_y, 0.0),
                    predator: dbool(&p, &k.predator, false),
                    prey: p.get(&k.prey).and_then(|v| array(&v)).unwrap_or_default(),
                    active: p
                        .get(&k.active_hours)
                        .and_then(|v| array(&v))
                        .map(|w| {
                            w.iter_shared()
                                .filter_map(|x| {
                                    let x = array(&x)?;
                                    Some((num(&x.get(0)?)?, num(&x.get(1)?)?))
                                })
                                .collect()
                        })
                        .unwrap_or_default(),
                    shore: p.contains_key(&k.shore),
                    cover: p.contains_key(&k.cover),
                    hide: p.contains_key(&k.hide),
                    back: dfloat(&p, &k.back, 0.0),
                    dash: dfloat(&p, &k.dash, 0.0),
                    bound: dfloat(&p, &k.bound, 0.0),
                    nose: dfloat(&p, &k.nose, 0.0),
                    danger: dfloat(&p, &k.danger, 0.0),
                    wary: p.contains_key(&k.wary),
                    shy: p.get(&k.shy).and_then(|v| array(&v)).and_then(|a| Some([num(&a.get(0)?)?, num(&a.get(1)?)?, num(&a.get(2)?)?])),
                    hop: p.get(&k.hop_s).and_then(|v| num(&v)).map(|h| (h, dfloat(&p, &k.sit_s, 0.0))),
                })
            })
            .collect();
        self.by_name = self.profiles.iter().enumerate().map(|(i, p)| (p.id.to_variant().hash_u32(), i)).collect();
    }

    /// wander.setup: 물가 지도도 다시 확인한다
    #[func]
    fn setup(&mut self) {
        self.reset();
        self.shore_stale = true;
    }

    #[func]
    fn reset(&mut self) {
        self.runtime.clear();
        self.clear_cache();
        self.decides = 0;
    }

    #[func]
    fn clear_cache(&mut self) {
        self.cache.clear();
        self.cache_key = None;
    }

    #[func]
    fn import_runtime(&mut self, d: VarDictionary) {
        self.runtime.clear();
        for key in d.keys_array().iter_shared() {
            let (Some(id), Some(row)) = (int(&key), ddict(&d, &key)) else {
                continue;
            };
            let rt = Rt::import(row, &self.k, &self.a);
            self.runtime.put(id, rt);
        }
    }

    #[func]
    fn export_runtime(&self) -> VarDictionary {
        let mut out = VarDictionary::new();
        for (id, rt) in &self.runtime.rows {
            out.set(&id.to_variant(), &rt.export(&self.k).to_variant());
        }
        out
    }

    #[func]
    fn take_decides(&mut self) -> i64 {
        std::mem::take(&mut self.decides)
    }

    /// wander.gd 의 set_world
    #[func]
    fn set_hooks(&mut self, ground: Callable, flee: Callable) {
        self.ground = Some(ground).filter(Callable::is_valid);
        self.corners.borrow_mut().clear();
        self.flee = Some(flee).filter(Callable::is_valid);
    }

    /// 마지막 stepper/step 에서 wander 부분에 쓴 시간 (재기용)
    #[func]
    fn last_wander_usec(&self) -> i64 {
        self.wander_usec
    }

    /// wander.step 과 같다
    #[func]
    #[allow(clippy::too_many_arguments)]
    fn step(&mut self, agents: VarArray, dt: f64, waterways: VarDictionary, minute: i64, weather: VarDictionary, held: VarArray, seed: i64, hz: f64) -> VarArray {
        let ways = Ways::read(&waterways, &self.k);
        let movers: Vec<Mover> = agents
            .iter_shared()
            .filter_map(|v| dict(&v))
            .map(|src| Mover {
                reuse: false,
                id: dint(&src, &self.k.agent_id, 0),
                species: self.species(&src),
                pos: dvec(&src, &self.k.position).unwrap_or(V2::ZERO),
                turn_dt: dfloat(&src, &self.k.turn_dt, dt),
                home_id: dint(&src, &self.k.home_cell_id, -1),
                hunger: dfloat(&src, &self.k.hunger, 0.0),
                food: src.get(&self.k.food_sources).and_then(|v| array(&v)),
                scheduled: src.contains_key(&self.k.hunger) || src.contains_key(&self.k.food_sources),
                idle: false,
                src,
            })
            .collect();
        let mut held_ids = Vec::new();
        let mut hunters = Vec::new();
        for h in held.iter_shared().filter_map(|v| dict(&v)) {
            let id = dint(&h, &self.k.agent_id, 0);
            held_ids.push(id);
            if let Some(species) = self.species(&h).filter(|&i| self.predator(i)) {
                hunters.push(Hunter { pos: dvec(&h, &self.k.position).unwrap_or(V2::ZERO), id, species });
            }
        }
        let input = StepIn { ways: &ways, minute, weather: &weather, held_ids: &held_ids, hunters: &hunters, sense: None, seed, hz };
        self.wander(movers, &input).iter().map(|d| d.out.to_variant()).collect()
    }

    /// animal_stepper.step 의 본체. 흔적 시계와 다람쥐(A06)는 GDScript 가 이어서 한다.
    /// 돌려주는 것: {"empty": true} 또는 {"moved", "squirrels": moved 안의 A06 자리, "before": id -> 계산 전 사전}
    #[func]
    fn stepper(&mut self, ctx: VarDictionary, dt: f64, direct: bool, seed: i64, hz: f64) -> VarDictionary {
        self.run_stepper(ctx, dt, direct, seed, hz)
    }
}

impl BionAnimals {
    fn species(&self, d: &VarDictionary) -> Option<usize> {
        let v = d.get_or_nil(&self.k.species_id);
        if v.get_type() != VariantType::STRING {
            return None;
        }
        let &i = self.by_name.get(&v.hash_u32())?;
        self.profiles.get(i).filter(|p| v.try_to::<GString>().is_ok_and(|id| p.id == id)).map(|_| i)
    }
    fn predator(&self, species: usize) -> bool {
        self.profiles.get(species).is_some_and(|p| p.predator)
    }

    fn is_active(&self, species: Option<usize>, minute: i64, rt: &mut Rt, has_needs: bool) -> bool {
        let scheduled = *rt.scheduled.get_or_insert(has_needs);
        if !scheduled {
            return true;
        }
        let Some(p) = species.and_then(|i| self.profiles.get(i)) else {
            return true;
        };
        if p.active.is_empty() {
            return true;
        }
        let hour = minute.rem_euclid(1440) as f64 / 60.0;
        p.active.iter().any(|&(start, end)| hour >= start && hour < end)
    }

    /// agents.gd 의 decide. threats 는 (자리, 번호)
    #[allow(clippy::too_many_arguments)]
    fn decide(
        &self,
        pos: V2,
        home: V2,
        hunger: f64,
        predator: bool,
        active: bool,
        wander: V2,
        food: Option<&VarArray>,
        skip: Option<&VarArray>,
        threats: &[(V2, i64)],
    ) -> Decision {
        let k = &self.k;
        let make = |act: Act, target: V2, target_id: Variant, can_eat: bool, distance: f64| {
            let mut d = VarDictionary::new();
            d.set(&k.k_action, self.a.name(act));
            d.set(&k.target, &gv(target).to_variant());
            d.set(&k.target_id, &target_id);
            d.set(&k.can_eat, &can_eat.to_variant());
            d.set(&k.distance_to_target, &distance.to_variant());
            Decision { dict: d, action: self.a.name(act).clone(), act, target: Some(target), target_id }
        };
        let mut best: Option<(f64, V2, i64)> = None;
        for &(at, id) in threats {
            let d = pos.dist(at);
            if d > PREDATOR_THREAT_RANGE_M {
                continue;
            }
            let better = match best {
                None => true,
                Some((bd, bp, _)) => d < bd || (d == bd && (at.x < bp.x || (at.x == bp.x && at.y < bp.y))),
            };
            if better {
                best = Some((d, at, id));
            }
        }
        if let Some((d, at, id)) = best {
            let mut dir = V2 { x: 1.0, y: 0.0 };
            if d > 0.0 {
                dir = pos.sub(at).div(d);
            }
            let wobble = (f64::from(pos.x) * 0.35 + f64::from(pos.y) * 0.23 + f64::from(at.x) * 0.11).sin() * 0.45;
            let target = pos.add(dir.rotated(wobble).mul(PREDATOR_THREAT_RANGE_M));
            return make(Act::Flee, target, id.to_variant(), false, pos.dist(target));
        }
        if !active {
            return make(Act::Rest, pos, Variant::nil(), false, 0.0);
        }
        if clampf(hunger, 0.0, 1.0) >= HUNGER_THRESHOLD {
            let mut best: Option<(f64, V2, Variant, bool)> = None;
            for entry in food.into_iter().flat_map(|f| f.iter_shared()) {
                let Some(food) = dict(&entry) else {
                    continue;
                };
                let id = food.get(&k.id).unwrap_or_default();
                if skip.is_some_and(|s| s.contains(&id)) {
                    continue;
                }
                let amount = food.get(&k.amount).and_then(|v| num(&v)).filter(|x| x.is_finite()).unwrap_or(1.0);
                if amount <= 0.0 {
                    continue;
                }
                let at = dvec(&food, &k.position).unwrap_or(V2::ZERO);
                let d = pos.dist(at);
                if d > 40.0 {
                    continue;
                }
                let better = match &best {
                    None => true,
                    Some((bd, bp, ..)) => d < *bd || (d == *bd && (at.x < bp.x || (at.x == bp.x && at.y < bp.y))),
                };
                if better {
                    let prey = food.get(&k.kind).is_some_and(|v| v.get_type() == VariantType::STRING && text(&v) == "prey");
                    best = Some((d, at, id, prey));
                }
            }
            if let Some((d, at, id, prey)) = best {
                let act = if predator || prey { Act::Chase } else { Act::Graze };
                return make(act, at, id, d <= 2.0, d);
            }
        }
        if pos.dist(home) > 80.0 {
            return make(Act::Return, home, Variant::nil(), false, pos.dist(home));
        }
        make(Act::Wander, wander, Variant::nil(), false, pos.dist(wander))
    }

    fn ensure_cache(&mut self, input: &StepIn) {
        let rain = input.weather.get(&self.k.rain).and_then(|v| num(&v)).filter(|x| x.is_finite()).map(|x| maxf(0.0, x)).unwrap_or(0.0);
        let ways = input.ways;
        let cs = ways.cell_size.filter(|c| c.is_finite()).unwrap_or(16.0);
        let arr = ways.heights.as_slice();
        let h0 = arr.first().map(|&x| f64::from(x)).unwrap_or(0.0);
        let hl = arr.last().map(|&x| f64::from(x)).unwrap_or(0.0);
        let key = (input.minute, rain, ways.size.unwrap_or(128), cs, h0, hl);
        if self.cache_key != Some(key) {
            self.cache.clear();
            self.cache_key = Some(key);
        }
    }

    fn build_shore(&mut self, ways: &Ways) {
        let (n, cs, half) = ways.step_grid();
        let key = if self.shore.of.is_empty() || self.shore_stale { Some((n, cs, ways.heights.len(), ways.heights.to_variant().hash_u32())) } else { self.shore_key };
        self.shore_stale = false;
        let side = n.clamp(0, Shore::MAX_SIDE) as usize;
        if key == self.shore_key && self.shore.of.len() == side * side {
            return;
        }
        self.shore_key = key;
        self.shore.build(&ways.water(), ways.heights.as_slice(), n, cs, half);
    }

    /// wander.gd 의 step
    fn wander(&mut self, movers: Vec<Mover>, input: &StepIn) -> Vec<Done> {
        let started = Instant::now();
        self.ensure_cache(input);
        let ways = input.ways;
        let (n, cs, half) = ways.step_grid();
        let heights = ways.heights.as_slice();
        let rain_raw = input.weather.get(&self.k.rain).and_then(|v| num(&v)).unwrap_or(0.0);
        let interval = 1.0 / maxf(1.0, input.hz);

        // 포식자 목록: 이번에 계산하는 동물, 그다음 쉬는 동물
        let mut preds: Vec<(V2, i64, usize)> = Vec::new();
        for m in &movers {
            if let Some(i) = m.species.filter(|&i| self.predator(i)) {
                preds.push((m.pos, m.id, i));
            }
        }
        preds.extend(input.hunters.iter().map(|h| (h.pos, h.id, h.species)));
        let mut seen: HashSet<i64> = HashSet::with_capacity(movers.len() + input.held_ids.len());
        seen.extend(input.held_ids.iter().copied());

        let mut runtime = std::mem::take(&mut self.runtime);
        let mut cache = std::mem::take(&mut self.cache);
        // 이번 걸음 앞에서 쉬고 있던 포식자
        let dozing: HashSet<i64> = preds.iter().map(|p| p.1).filter(|id| runtime.at.get(id).and_then(|&i| runtime.rows.get(i)).and_then(|r| r.1.decision.as_ref()).is_some_and(|d| !d.dict.is_empty() && d.act == Act::Rest)).collect();
        let mut result = Vec::with_capacity(movers.len());
        let mut rng: Option<Gd<RandomNumberGenerator>> = None;
        let mut threats: Vec<(V2, i64)> = Vec::new();
        let unknown = Profile::default();
        let feet = self.ground.clone();
        let corners = std::mem::take(&mut self.corners);
        let flee_hook = self.flee.clone();

        for mover in movers {
            let Mover { src, reuse, id: aid, species: sp, pos: at, turn_dt: own_dt, home_id, hunger: src_hunger, food, scheduled, idle } = mover;
            seen.insert(aid);
            let dt_cap = if own_dt.is_finite() && own_dt > 0.0 { minf(own_dt, 0.25) } else { 0.0 };
            let mut pos = at;
            let loco = sp.and_then(|i| self.profiles.get(i)).map(|p| p.loco).unwrap_or(Loco::Land);

            let slot = match runtime.at.get(&aid) {
                Some(&i) if runtime.rows.get(i).is_some_and(|r| !r.1.is_empty()) => i,
                _ => runtime.put(aid, Rt::new(pos, &self.k, &self.a)),
            };
            let Some((_, rt)) = runtime.rows.get_mut(slot) else {
                continue;
            };
            rt.timer = Some(rt.timer.unwrap_or(0.0) - dt_cap);
            rt.retry_left = Some(rt.retry_left.unwrap_or(0.0) - dt_cap);

            let mut home = if home_id >= 0 {
                let (cx, cy) = (home_id % 128, home_id / 128);
                if cx < 128 && cy < 128 {
                    V2::of(-1024.0 + (cx as f64 + 0.5) * 16.0, -1024.0 + (cy as f64 + 0.5) * 16.0)
                } else {
                    pos
                }
            } else {
                pos
            };
            let is_shore = sp.and_then(|i| self.profiles.get(i)).is_some_and(|p| p.shore);
            let mut wet_at: Option<V2> = None;
            if is_shore && !heights.is_empty() {
                self.build_shore(ways);
                if let Some((land, wet)) = self.shore.near(home, n, cs, half) {
                    home = land;
                    wet_at = Some(wet);
                    if pos.dist(wet) > 30.0 {
                        pos = home;
                        rt.wander_target = Some(gv(home).to_variant());
                    }
                }
            }
            let p = sp.and_then(|i| self.profiles.get(i)).unwrap_or(&unknown);
            // 놀란 토끼는 뭍 동물처럼 물을 피한다
            let loco = if p.hide && rt.mind.as_ref().is_some_and(|m| m.alert >= 0.25) { Loco::Land } else { loco };
            let mut wander = rt.wander_target.as_ref().and_then(vec2).unwrap_or(pos);
            if wet_at.is_some_and(|wet| wander.dist(wet) > 30.0) {
                wander = home;
                rt.wander_target = Some(gv(wander).to_variant());
            }
            if wet_at.is_none() && wander == pos && pos.dist(home) <= 80.0 {
                let ang = (aid % 8) as f64 * TAU / 8.0;
                wander = home.add(V2::of(ang.cos(), ang.sin()).mul(40.0));
                rt.wander_target = Some(gv(wander).to_variant());
            }
            let active_now = self.is_active(sp, input.minute, rt, scheduled) || (p.shore && rain_raw > 0.0);
            let active_changed = rt.active_prev.is_some_and(|x| x != active_now);
            rt.active_prev = Some(active_now);

            let mut ground = Ground { water: ways.water(), heights, n, cs, half, minute: input.minute, rain: rain_raw, cache: &mut cache, feet: feet.as_ref(), corners: Some(&corners), dry: loco == Loco::Land && !p.shore, fish: ways.fish.as_ref().map(|a| a.as_slice()) };
            let arrived = pos.dist2(wander) <= 1.0;
            let blocked = ground.forbidden(wander, loco);
            let wander_stopped = rt.stopped.unwrap_or(false);
            let need_pick = active_now && rt.retry_left.unwrap_or(0.0) <= 0.0 && (arrived || blocked || wander_stopped);
            let mut found = false;
            if need_pick {
                let wp = rt.wp_idx.unwrap_or(0).wrapping_add(1);
                rt.wp_idx = Some(wp);
                let rng = rng.get_or_insert_with(RandomNumberGenerator::new_gd);
                let seed = varray![aid, wp, input.seed].to_variant().hash_u32();
                rng.set_seed(u64::from(seed));
                for _ in 0..12 {
                    let reach = f64::from(if wet_at.is_none() { rng.randf_range(20.0, 40.0) } else { rng.randf_range(1.5, 6.0) });
                    let angle = f64::from(rng.randf_range(0.0, TAU as f32));
                    let cand = home.add(V2::from_angle(angle).mul(reach));
                    if cand.dist(pos) > 1.0 && !ground.forbidden(cand, loco) {
                        wander = cand;
                        rt.wander_target = Some(gv(wander).to_variant());
                        found = true;
                        break;
                    }
                }
                if !found && wet_at.is_none() {
                    'search: for base in [home, pos] {
                        for radius in [24.0, 32.0, 40.0, 48.0, 60.0, 72.0, 80.0] {
                            for idx in 0..16 {
                                let a = (aid % 8) as f64 * TAU / 8.0 + idx as f64 * TAU / 16.0;
                                let cand = base.add(V2::of(a.cos(), a.sin()).mul(radius));
                                if cand.dist(pos) > 1.0 && !ground.forbidden(cand, loco) {
                                    wander = cand;
                                    rt.wander_target = Some(gv(wander).to_variant());
                                    found = true;
                                    break 'search;
                                }
                            }
                        }
                    }
                }
                rt.retry_left = Some(interval);
            }
            if rt.force_decide.unwrap_or(false) {
                rt.timer = Some(0.0);
                rt.force_decide = Some(false);
            }
            if found || active_changed {
                rt.timer = Some(0.0);
            }
            if rt.timer.unwrap_or(0.0) <= 0.0 {
                threats.clear();
                if let Some(mine) = sp.and_then(|i| self.profiles.get(i)) {
                    for &(at, id, hunter) in &preds {
                        let danger = self.profiles.get(hunter).map_or(0.0, |h| h.danger);
                        let range = if danger > 0.0 {
                            if dozing.contains(&id) {
                                (danger * 0.35).max(10.0) // 졸아도 10m 안은 위험. wander.gd 와 같다
                            } else {
                                danger
                            }
                        } else {
                            PREDATOR_THREAT_RANGE_M
                        };
                        if pos.dist(at) > range || id == aid {
                            continue;
                        }
                        if self.profiles.get(hunter).is_some_and(|h| h.prey.contains(&mine.id.to_variant())) {
                            threats.push((at, id));
                        }
                    }
                }
                let skip = rt.food_skip.as_ref().and_then(array);
                let food = food.as_ref().filter(|_| active_now && src_hunger >= HUNGER_THRESHOLD);
                let hunger = src_hunger;
                let hunger = if hunger.is_finite() { hunger } else { 0.0 };
                rt.decision = Some(self.decide(pos, home, hunger, p.predator, active_now, wander, food, skip.as_ref(), &threats));
                self.decides += 1;
                rt.timer = Some(if rt.phased.unwrap_or(false) { interval } else { interval * (1 + aid.rem_euclid(10)) as f64 / 10.0 });
                rt.phased = Some(true);
            }

            let (action, act, mut target, target_id) = match rt.decision.as_ref().filter(|d| !d.dict.is_empty()) {
                Some(d) => (d.action.clone(), d.act, d.target.unwrap_or(pos), d.target_id.clone()),
                None => (self.a.wander.clone(), Act::Wander, wander, Variant::nil()),
            };
            let mut desired = match act {
                Act::Rest => 0.0,
                _ => match loco {
                    Loco::Air => maxf(0.0, p.fly),
                    Loco::Water => maxf(0.0, p.swim),
                    _ => {
                        let (first, second) = if act == Act::Flee { (p.run, p.walk) } else { (p.walk, p.run) };
                        let first = maxf(0.0, first);
                        if first > 0.0 {
                            first
                        } else {
                            maxf(0.0, second)
                        }
                    }
                },
            };
            if act == Act::Flee {
                if let Some(wet) = wet_at {
                    target = wet;
                }
            }
            // 개구리: 짧게 뛰고 오래 앉는다
            let mut sitting = false;
            if let Some((hop, sit)) = p.hop {
                if act != Act::Flee && act != Act::Rest {
                    let clock = rt.hop_clock.unwrap_or(aid.rem_euclid(11) as f64 * 0.5) + dt_cap;
                    rt.hop_clock = Some(clock);
                    sitting = fposmod(clock, hop + sit) >= hop;
                    if sitting {
                        desired = 0.0;
                    }
                }
            }
            // 알아챔: 알아채는 종만. 결정은 여기 한 곳에서 한다
            let mut action = action;
            let mut act = act;
            let mut mode: Option<mind::Mode> = None;
            if let Some(sense) = input.sense.as_ref().filter(|s| p.wary && (p.shy.is_none() || rt.mind.is_some() || pos.dist(s.at) <= 40.0)) {
                let m = rt.mind.get_or_insert_with(|| mind::Mind::new(pos));
                mode = Some(m.notice(&mut ground, pos, dt_cap, sense, p.shy, p.nose));
            }
            let mut accel = 4.0;
            let mut covered: Option<Vector3> = None;
            // 토끼(hide)는 달아나지 않을 때도 묻는다: 배율 0 은 숨은 채, 음수는 상관없음
            let fleeing = mode == Some(mind::Mode::Flee);
            if (fleeing && p.cover) || (p.hide && mode.is_some()) {
                if let (Some(hook), Some(m), Some(sense)) = (flee_hook.as_ref(), rt.mind.as_ref(), input.sense.as_ref()) {
                    let from = if p.hide { sense.at } else { m.at() };
                    let key = if p.hide { -1 - aid } else { aid };
                    let calm = p.hide && !fleeing;
                    let got = hook.call(&[key.to_variant(), gv(pos).to_variant(), gv(from).to_variant(), gv(home).to_variant(), (if calm { -dt_cap } else { dt_cap }).to_variant()]);
                    covered = got.try_to::<Vector3>().ok().filter(|c| c.z >= 0.0);
                    if covered.is_some_and(|c| c.z <= 0.0) {
                        mode = Some(mind::Mode::Look); // 멈춰서 돌아본다
                    }
                }
            }
            if let (Some(mind::Mode::Flee), Some(sense)) = (mode, input.sense.as_ref()) {
                act = Act::Flee;
                action = self.a.name(Act::Flee).clone();
                desired = maxf(0.0, p.run);
                if let Some(m) = rt.mind.as_ref() {
                    target = m.escape(&mut ground, pos, rt.heading.unwrap_or(0.0), loco);
                }
                // 물가 종: 물이 사람 반대쪽이면 물로, 아니면 반대쪽으로 크게 뛴다
                if let Some(wet) = wet_at.filter(|w| w.dist(sense.at) > pos.dist(sense.at) + 1.0) {
                    target = wet;
                }
                if let Some(c) = covered {
                    let goal = V2 { x: c.x, y: c.y };
                    if !ground.forbidden(pos.add(goal.sub(pos).limit_length(3.0)), loco) && !ground.forbidden(goal, loco) {
                        target = goal;
                    }
                    desired *= f64::from(c.z);
                }
                accel = if p.dash > 0.0 { p.dash } else { 30.0 };
            } else if p.back > 0.0 && !(p.hide && covered.is_some()) && mode == Some(mind::Mode::Look) && input.sense.as_ref().zip(rt.mind.as_ref()).is_some_and(|(s, m)| m.backs(pos, s, p.back)) {
                mode = Some(mind::Mode::Back);
                act = Act::Wander;
                action = self.a.wander.clone();
                if let Some(m) = rt.mind.as_ref() {
                    target = m.escape(&mut ground, pos, rt.heading.unwrap_or(0.0), loco);
                }
                desired = (maxf(0.0, p.walk) * 2.0).min(maxf(p.run * 0.6, p.walk));
                accel = 8.0;
                // 토끼: 걸어오는 사람(살금살금은 0)에게서는 가까운 덤불 뒤로 물러난다. wander.gd 와 같다
                if let (true, Some(hook), Some(sense)) = (p.hide, flee_hook.as_ref(), input.sense.as_ref()) {
                    if sense.speed >= 0.3 {
                        let key = -1_000_000 - aid;
                        let got = hook.call(&[key.to_variant(), gv(pos).to_variant(), gv(sense.at).to_variant(), gv(home).to_variant(), dt_cap.to_variant()]);
                        if let Ok(c) = got.try_to::<Vector3>() {
                            let spot = V2 { x: c.x, y: c.y };
                            if c.z == 0.0 {
                                mode = Some(mind::Mode::Look); // 쉼으로 두지 않는다(wander.gd 와 같다)
                                target = pos;
                                desired = 0.0;
                                accel = 40.0;
                            } else if c.z > 0.0 && !ground.forbidden(pos.add(spot.sub(pos).limit_length(3.0)), loco) && !ground.forbidden(spot, loco) {
                                target = spot;
                            }
                        }
                    }
                }
            } else if p.back > 0.0 && mode == Some(mind::Mode::Ear) && input.sense.as_ref().is_some_and(|s| pos.dist(s.at) >= mind::room(p.shy)) {
                // 먹던 것을 멈추고 고개를 든다
                act = Act::Rest;
                action = self.a.name(Act::Rest).clone();
                desired = 0.0;
                accel = 8.0;
            } else if mode == Some(mind::Mode::Look) || (idle &&!(act == Act::Graze && pos.dist(target) > 12.0)) {
                act = Act::Rest;
                action = self.a.name(Act::Rest).clone();
                desired = 0.0;
                accel = 40.0;
            } else if let Some(by) = input.sense.as_ref().map(|s| s.at).filter(|&by| mode.is_some() && pos.dist(by) < mind::room(p.shy)) {
                // 가만히 선 사람은 돌아서 간다
                target = mind::Mind::around(&mut ground, pos, by, rt.heading.unwrap_or(0.0), loco);
            }
            // 밤송꼬리: 고른 덤불 곁으로 걸어가 서서 덤불을 본다(알아채고 돌아보거나 달아날 때는 빼고)
            let mut face_to: Option<V2> = None;
            if !(matches!(mode, Some(mind::Mode::Flee) | Some(mind::Mode::Look) | Some(mind::Mode::Back)) || (p.back > 0.0 && mode == Some(mind::Mode::Ear))) {
                let spot = |name: &str| src.get(name).and_then(|v| vec2(&v));
                if let (Some(stand), Some(at)) = (spot("bush_stand"), spot("bush_at")) {
                    let left = pos.dist(stand);
                    if left <= 0.3 {
                        act = Act::Rest;
                        action = self.a.name(Act::Rest).clone();
                        desired = 0.0;
                        accel = 40.0;
                        face_to = Some(at);
                    } else {
                        target = stand;
                        if act != Act::Graze {
                            act = Act::Wander;
                            action = self.a.wander.clone();
                        }
                        desired = maxf(0.0, p.walk);
                        if left < 3.0 {
                            desired = minf(desired, 0.4 + left);
                            accel = 20.0;
                        }
                    }
                }
            }
            // 뒤를 보고 있으면 몸부터 돌린다(사람 쪽으로 몇 걸음 가지 않게)
            let turning = p.back > 0.0 && matches!(mode, Some(mind::Mode::Flee) | Some(mind::Mode::Back)) && target != pos;
            if turning && wrapf(target.sub(pos).angle() - rt.heading.unwrap_or(0.0), -PI, PI).abs() > 1.6 {
                desired *= 0.25;
            }
            // 밤송꼬리는 미끄러지듯 가지 않는다: 두세 번 뛰고 멈춰 고개를 든 뒤 다시 간다
            let mut paused = false;
            if p.bound > 0.0 && !matches!(mode, Some(mind::Mode::Flee) | Some(mind::Mode::Look) | Some(mind::Mode::Back)) && act != Act::Rest && desired >= p.walk {
                let clock = rt.hop_clock.unwrap_or(aid.rem_euclid(11) as f64 * 0.31) + dt_cap;
                rt.hop_clock = Some(clock);
                let beat = (clock / 1.4).floor() as i64;
                paused = fposmod(clock, 1.4) >= 0.85 - 0.1 * (aid * 3 + beat * 7).rem_euclid(3) as f64;
                desired = if paused { 0.0 } else { p.bound };
                accel = 40.0;
                sitting = sitting || paused;
            }
            let speed = rt.speed.unwrap_or(0.0);
            let mut cur_speed = speed + clampf(desired - speed, -accel * dt_cap, accel * dt_cap);
            rt.speed = Some(cur_speed);
            let mut heading = rt.heading.unwrap_or(0.0);
            let mut turn_rate = clampf(18.0 / maxf(cur_speed, 4.0), 0.9, 4.5);
            if mode == Some(mind::Mode::Flee) {
                turn_rate = 10.0;
            }
            if mode == Some(mind::Mode::Back) {
                turn_rate = 6.0;
            }
            if let Some(watch) = rt.mind.as_ref().filter(|_| mode == Some(mind::Mode::Look) && !p.hide).map(|m| m.at()) {
                if watch != pos {
                    heading += clampf(wrapf(watch.sub(pos).angle() - heading, -PI, PI), -6.0 * dt_cap, 6.0 * dt_cap);
                }
            }
            if let Some(at) = face_to.filter(|&at| at != pos) {
                heading += clampf(wrapf(at.sub(pos).angle() - heading, -PI, PI), -6.0 * dt_cap, 6.0 * dt_cap);
            }
            if target != pos && act != Act::Rest {
                let delta = wrapf(target.sub(pos).angle() - heading, -PI, PI);
                heading += clampf(delta, -turn_rate * dt_cap, turn_rate * dt_cap);
            }
            rt.heading = Some(heading);

            let mut new_pos;
            let mut adv_ate = false;
            let mut adv_hunger = src_hunger;
            let eating = act == Act::Graze || act == Act::Chase;
            let already = dt_cap > 0.0 && ground.forbidden(pos, loco);
            if already && ground.walks_dry() && ground.true_depth(pos) > WET_M {
                // 물에 들어 있으면 쉬던 참이라도 걸어 나온다
                cur_speed = maxf(cur_speed, maxf(0.0, p.walk));
                rt.speed = Some(cur_speed);
                let out_dir = ground.shallow_dir(pos, home);
                if out_dir != V2::ZERO {
                    heading = out_dir.angle();
                    rt.heading = Some(heading);
                }
                new_pos = pos.add(out_dir.mul(cur_speed * dt_cap));
            } else if already && loco == Loco::Water && ground.feet.is_some() {
                cur_speed = maxf(cur_speed, maxf(0.0, p.swim) * 0.5);
                rt.speed = Some(cur_speed);
                new_pos = ground.deeper(pos, cur_speed * dt_cap);
                if new_pos != pos {
                    heading = new_pos.sub(pos).angle();
                    rt.heading = Some(heading);
                }
            } else if already {
                new_pos = if loco == Loco::Land { ground.escape_land(pos, cur_speed * dt_cap) } else { ground.escape_open(pos, loco, cur_speed * dt_cap) };
            } else {
                let mut step_len = cur_speed * dt_cap;
                if act != Act::Rest {
                    step_len = minf(step_len, pos.dist(target));
                }
                new_pos = pos.add(V2::from_angle(heading).mul(step_len));
                adv_ate = eating && new_pos.dist(target) <= 2.0;
                adv_hunger = if adv_ate { maxf(0.0, clampf(src_hunger, 0.0, 1.0) - 0.35) } else { src_hunger };
                if new_pos != pos && ground.forbidden(new_pos, loco) {
                    let sx = V2 { x: new_pos.x, y: pos.y };
                    let sy = V2 { x: pos.x, y: new_pos.y };
                    new_pos = if !ground.forbidden(sx, loco) {
                        sx
                    } else if !ground.forbidden(sy, loco) {
                        sy
                    } else {
                        pos
                    };
                }
            }
            rt.prev_action = Some(action.clone());
            if let Some(m) = rt.mind.as_mut().filter(|_| mode == Some(mind::Mode::Flee) && dt_cap > 0.0) {
                m.blocked(pos.dist(new_pos), cur_speed, dt_cap);
            }
            let ate = adv_ate && new_pos.dist(target) <= 2.0;
            let still = !sitting && dt_cap > 0.0 && new_pos == pos;
            let wander_stuck_now = still && act == Act::Wander;
            let food_stuck = still && eating && !ate;
            let mut stuck_time = if food_stuck { rt.stuck_time.unwrap_or(0.0) + dt_cap } else { 0.0 };
            let mut skipped_now = false;
            if stuck_time > 0.5 {
                let mut skip = rt.food_skip.as_ref().and_then(array).unwrap_or_default();
                if !target_id.is_nil() && !skip.contains(&target_id) {
                    skip.push(&target_id);
                }
                rt.food_skip = Some(skip.to_variant());
                rt.force_decide = Some(true);
                rt.timer = Some(0.0);
                stuck_time = 0.0;
                skipped_now = true;
            }
            rt.stuck_time = Some(stuck_time);
            rt.stopped = Some(wander_stuck_now || skipped_now);
            if ate {
                rt.force_decide = Some(true);
                rt.timer = Some(0.0);
            }
            let mut y = ground.snap_y(new_pos, p.flight_y, loco);
            if loco == Loco::Land {
                // 보이는 땅을 알면 그 자리의 실제 수심으로 본다. 칸 수심으로는 마른 둔덕이 칸 수면 아래로 덮여 1.58m 파묻혔다
                if ground.feet.is_some() {
                    let depth = ground.true_depth(new_pos);
                    if depth > 0.2 {
                        y = ground.water.level(new_pos, ground.minute, ground.rain) - 0.02;
                    }
                } else {
                    let (surface, depth) = ground.sample(new_pos);
                    if f64::from(depth) > 0.2 {
                        y = f64::from(surface) - 0.02;
                    }
                }
            }
            let mut out = if reuse { src } else { src.duplicate_shallow() };
            let p3 = Vector3::new(new_pos.x, y as f32, new_pos.y);
            let k = &self.k;
            out.set(&k.position, &gv(new_pos).to_variant());
            out.set(&k.position_3d, &p3.to_variant());
            out.set(&k.y, &f64::from(p3.y).to_variant());
            out.set(&k.heading, &heading.to_variant());
            out.set(&k.speed_mps, &cur_speed.to_variant());
            out.set(&k.k_action, &action);
            out.set(&k.moved_distance, &pos.dist(new_pos).to_variant());
            out.set(&k.delta, &gv(new_pos.sub(pos)).to_variant());
            out.set(&k.hunger, &(if ate { adv_hunger } else { src_hunger }).to_variant());
            out.set(&k.ate, &ate.to_variant());
            if ground.walks_dry() {
                out.set(&k.wet, &(ground.true_depth(new_pos) > 0.02).to_variant());
            }
            if let Some(mode) = mode {
                out.set(&k.alert, &rt.mind.as_ref().map_or(0.0, |m| m.alert).to_variant());
                let name = if paused && mode == mind::Mode::Calm { "ear" } else { mode.name() }; // 멈춘 동안 고개를 든다
                out.set(&k.mind, &GString::from(name).to_variant());
            }
            let resting = act == Act::Rest && cur_speed <= 0.01;
            result.push(Done { out, id: aid, pos: new_pos, hunger: if ate { adv_hunger } else { src_hunger }, resting });
        }
        runtime.keep(&seen);
        self.runtime = runtime;
        self.cache = cache;
        self.corners = corners;
        self.wander_usec = i64::try_from(started.elapsed().as_micros()).unwrap_or(0);
        result
    }

    /// animal_stepper.gd 의 _take_turns. 이번 프레임에 계산할 동물과 그동안 흐른 시간
    fn take_turns(&mut self, agents: &[(i64, VarDictionary)], player: V2, dt: f64, new_minute: bool) -> HashMap<i64, f64> {
        const CLOSE_M: f64 = 30.0;
        const MID_S: f64 = 0.05;
        const SLOW_S: f64 = 0.2;
        let mut go: HashMap<i64, f64> = HashMap::new();
        let mut waits: HashMap<i64, f64> = HashMap::with_capacity(agents.len());
        let mut slow: Vec<(i32, i32)> = Vec::new();
        let mut mid: Vec<(i32, i32)> = Vec::new();
        for (id, agent) in agents {
            if !self.turns.contains_key(id) {
                let turn = Turn { species: None, squirrel: false, species_value: Variant::nil(), wait: 0.0, last: None, frozen: false };
                self.turns.insert(*id, turn);
            }
            let value = agent.get_or_nil(&self.k.species_id);
            if self.turns.get(id).is_some_and(|t| t.species_value != value) {
                let species = self.species(agent);
                let squirrel = value == self.a.squirrel;
                if let Some(turn) = self.turns.get_mut(id) {
                    turn.species = species;
                    turn.squirrel = squirrel;
                    turn.species_value = value;
                }
            }
            let Some(turn) = self.turns.get(id) else {
                continue;
            };
            let waited = turn.wait + dt;
            waits.insert(*id, waited);
            let mut is_slow = false;
            let mut is_mid = false;
            if !turn.squirrel {
                if let Some((_, resting)) = turn.last {
                    if resting {
                        is_slow = true;
                    } else {
                        let away = dvec(agent, &self.k.position).unwrap_or(V2::INF).dist(player);
                        if away > CLOSE_M || away > 25.0 {
                            let water = turn.species.and_then(|i| self.profiles.get(i)).is_some_and(|p| p.loco == Loco::Water);
                            is_slow = away > (if water { 25.0 } else { 85.0 });
                            is_mid = !is_slow && away > CLOSE_M && !new_minute;
                        }
                    }
                }
            }
            if is_slow {
                slow.push((-((waited * 1_000_000.0) as i64) as i32, *id as i32));
            } else if is_mid {
                mid.push((-((waited * 1_000_000.0) as i64) as i32, *id as i32));
            } else {
                go.insert(*id, waited);
            }
        }
        for (mut queue, part) in [(mid, dt / MID_S), (slow, dt / SLOW_S)] {
            queue.sort_unstable();
            let count = ((queue.len() as f64 * part).ceil().max(0.0) as usize).min(queue.len());
            for &(_, id) in queue.iter().take(count) {
                let id = i64::from(id);
                go.insert(id, waits.get(&id).copied().unwrap_or(0.0));
            }
        }
        for (id, turn) in &mut self.turns {
            if let Some(&waited) = waits.get(id) {
                turn.wait = if go.contains_key(id) { 0.0 } else { waited };
            }
        }
        // 사라진 동물을 지운다
        if self.turns.len() > waits.len() {
            self.turns.retain(|id, _| waits.contains_key(id));
        }
        go
    }

    /// animal_stepper.gd 의 _find_food_sources
    #[allow(clippy::too_many_arguments)]
    fn find_food(&self, species: Option<usize>, position: V2, diet: &VarArray, plants: &VarDictionary, ways: &Ways, minute: i64, rain: f64) -> VarArray {
        let mut sources = VarArray::new();
        if position == V2::INF {
            return sources;
        }
        let mut loco = Loco::Land;
        if ways.has_heights {
            loco = species.and_then(|i| self.profiles.get(i)).map(|p| p.loco).unwrap_or(Loco::Land);
        }
        let (n, cs, _) = ways.step_grid();
        let heights = ways.heights.as_slice();
        let (px, py) = (f64::from(position.x), f64::from(position.y));
        // world_to_cell 은 밖(NaN 포함)이면 (-1, -1) 이다
        let inside = |v: f64| (-1024.0..1024.0).contains(&v);
        let base = if inside(px) && inside(py) { (((px + 1024.0) / 16.0).floor() as i64, ((py + 1024.0) / 16.0).floor() as i64) } else { (-1, -1) };
        for dx in -3..4 {
            for dy in -3..4 {
                let (cx, cy) = (base.0 + dx, base.1 + dy);
                if !(0..128).contains(&cx) || !(0..128).contains(&cy) {
                    continue;
                }
                let cell = cy * 128 + cx;
                let center = V2::of(-1024.0 + (cx as f64 + 0.5) * 16.0, -1024.0 + (cy as f64 + 0.5) * 16.0);
                if center.dist(position) > 40.0 {
                    continue;
                }
                if ways.has_heights && loco != Loco::Air {
                    let depth = if ways.has_size { ways.water().at(center, minute, rain).depth } else { 0.0 };
                    let depth = if depth.is_finite() { maxf(0.0, depth) } else { 0.0 };
                    let slope = core::slope(heights, n, cs, center);
                    let skip = match loco {
                        Loco::Water => depth <= 0.15,
                        Loco::Amphibious => slope > 0.85,
                        _ => depth > 0.2 || slope > 0.85,
                    };
                    if skip {
                        continue;
                    }
                }
                for plant in diet.iter_shared() {
                    let Some(arr) = plants.get(&plant).and_then(|v| v.try_to::<PackedFloat32Array>().ok()) else {
                        continue;
                    };
                    let Some(&have) = arr.as_slice().get(cell as usize) else {
                        continue;
                    };
                    let amount = minf(f64::from(have), 100.0);
                    if amount <= 0.0 {
                        continue;
                    }
                    let mut food = VarDictionary::new();
                    food.set(&self.k.id, &cell.to_variant());
                    food.set(&self.k.position, &gv(center).to_variant());
                    food.set(&self.k.amount, &amount.to_variant());
                    sources.push(&food.to_variant());
                }
            }
        }
        sources
    }

    /// 지금 켜진 동물 (번호, 사전). direct 면 activation.gd 의 안쪽 목록을 읽기만 해서 200개를 베끼지 않는다(둘째 값 true)
    fn active_agents(&self, activation: &mut Gd<Object>, direct: bool) -> (Vec<(i64, VarDictionary)>, bool) {
        if direct {
            let rows = dict(&activation.get("_active"));
            let order = activation.get("_active_order").try_to::<Array<i64>>().ok();
            if let (Some(rows), Some(order)) = (rows, order) {
                return (order.iter_shared().filter_map(|id| Some((id, ddict(&rows, &id.to_variant())?))).collect(), true);
            }
        }
        let list = array(&activation.call("get_active_agents", &[])).unwrap_or_default();
        let rows = list.iter_shared().filter_map(|v| dict(&v)).filter_map(|row| {
            let id = row.get_or_nil(&self.k.agent_id);
            if id.get_type() != VariantType::INT {
                return None;
            }
            Some((id.try_to::<i64>().ok()?, row))
        });
        (rows.collect(), false)
    }

    fn run_stepper(&mut self, ctx: VarDictionary, dt: f64, direct: bool, seed: i64, hz: f64) -> VarDictionary {
        let mut answer = VarDictionary::new();
        let text_key = |t: &str| GString::from(t).to_variant();
        let (Some(mut store), Some(mut activation)) = (ctx.get(&text_key("store")).and_then(|v| dict(&v)), ctx.get(&text_key("activation")).and_then(|v| object(&v))) else {
            return answer;
        };
        let (agents, borrowed) = self.active_agents(&mut activation, direct);
        if agents.is_empty() {
            answer.set(&text_key("empty"), &true.to_variant());
            return answer;
        }
        let mut catalog = ctx.get(&self.k.catalog).and_then(|v| object(&v));
        let plants = dict_or_new(&ctx, &text_key("plant_biomass_map"));
        let waterways = dict_or_new(&ctx, &text_key("waterways"));
        let weather = dict_or_new(&ctx, &text_key("weather"));
        let player = dvec(&ctx, &text_key("player_pos")).unwrap_or(V2::ZERO);
        let now = dint(&ctx, &self.k.minute, 0);
        let plant_version = dint(&ctx, &text_key("plant_version"), 0);
        let ways = Ways::read(&waterways, &self.k);
        let sense = ddict(&ctx, &text_key("sense")).map(|s| mind::Sense::read(&s, player));
        let rain = weather.get(&self.k.rain).and_then(|v| num(&v)).unwrap_or(0.0);

        let mut appetites = dict_or_new(&store, &self.k.appetites);
        let mut food_cache = dict_or_new(&store, &self.k.food_cache);
        let mut diets = dict_or_new(&store, &self.k.diets);
        let mut food_minute = dict_or_new(&store, &self.k.food_minute);
        let new_minute = dint(&store, &self.k.turn_minute, now) != now;
        store.set(&self.k.turn_minute, &now.to_variant());

        if int(&store.get_or_nil(&self.k.turn_token)) != Some(self.token) {
            self.turns.clear();
            self.token = TOKEN.fetch_add(1, Ordering::Relaxed);
            store.set(&self.k.turn_token, &self.token.to_variant());
        }
        let turns = self.take_turns(&agents, player, dt, new_minute);

        // 이번 프레임에 먹이를 다시 찾을 동물 (_due_food)
        let mut due_keys: Vec<(i32, i32)> = Vec::new();
        for (id, _) in &agents {
            if !turns.contains_key(id) {
                continue;
            }
            let squirrel = self.turns.get(id).is_some_and(|t| t.squirrel);
            let key = id.to_variant();
            if !squirrel && !ddict(&appetites, &key).is_some_and(|a| dfloat(&a, &self.k.hunger, 0.0) >= 0.35) {
                continue;
            }
            if !food_cache.contains_key(&key) {
                continue;
            }
            let minute = dint(&food_minute, &key, -1);
            let version = ddict(&appetites, &key).map(|a| dint(&a, &self.k.version, plant_version)).unwrap_or(plant_version);
            if minute < now || version != plant_version {
                due_keys.push((minute as i32, *id as i32));
            }
        }
        due_keys.sort_unstable();
        let due: HashSet<i64> = due_keys.iter().take(4).map(|&(_, id)| i64::from(id)).collect();

        let mut first_left = 6;
        let mut active_ids: HashSet<i64> = HashSet::with_capacity(agents.len());
        let mut before_hunger: HashMap<i64, f64> = HashMap::new();
        let mut before_by_id = VarDictionary::new();
        let mut enriched: Vec<Mover> = Vec::with_capacity(turns.len());
        let mut held_ids: Vec<i64> = Vec::with_capacity(agents.len());
        let mut hunters: Vec<Hunter> = Vec::new();
        for (id, row) in &agents {
            let key_id = *id;
            active_ids.insert(key_id);
            let (species, squirrel) = self.turns.get(&key_id).map(|t| (t.species, t.squirrel)).unwrap_or((None, false));
            let Some(&turn_dt) = turns.get(&key_id) else {
                held_ids.push(key_id);
                if let Some(species) = species.filter(|&i| self.predator(i)) {
                    hunters.push(Hunter { pos: dvec(row, &self.k.position).unwrap_or(V2::ZERO), id: key_id, species });
                }
                continue;
            };
            let key = key_id.to_variant();
            // 빌린 사전은 activation 의 것이므로 반드시 베낀다
            let mut agent = if borrowed { row.duplicate_shallow() } else { row.clone() };
            agent.set(&self.k.turn_dt, &turn_dt.to_variant());
            let previous = dict_or_new(&appetites, &key);
            let elapsed = (now - dint(&previous, &self.k.minute, now)).max(0);
            let hunger = clampf(dfloat(&previous, &self.k.hunger, 0.0) + elapsed as f64 / 1440.0, 0.0, 1.0);
            let mut refresh = due.contains(&key_id);
            if !food_cache.contains_key(&key) && (first_left > 0 || squirrel) {
                first_left -= 1;
                refresh = true;
            }
            let mut food = VarArray::new();
            let position = dvec(row, &self.k.position);
            if refresh {
                let diet_key = text(&row.get_or_nil(&self.k.species_id)).to_variant();
                let mut diet = VarArray::new();
                if !diets.contains_key(&diet_key) {
                    if let Some(catalog) = catalog.as_mut() {
                        let info = dict(&catalog.call("get_species", std::slice::from_ref(&diet_key)));
                        if let Some(raw) = info.and_then(|i| i.get(&self.k.diet)).and_then(|v| array(&v)) {
                            diet = raw;
                        }
                    }
                    diets.set(&diet_key, &diet.to_variant());
                } else if let Some(stored) = diets.get(&diet_key).and_then(|v| array(&v)) {
                    diet = stored;
                }
                food = self.find_food(species, position.unwrap_or(V2::INF), &diet, &plants, &ways, now, rain);
                food_cache.set(&key, &food.to_variant());
                food_minute.set(&key, &now.to_variant());
            } else if let Some(cached) = food_cache.get(&key).and_then(|v| array(&v)) {
                food = cached;
            }
            agent.set(&self.k.food_sources, &food.to_variant());
            agent.set(&self.k.hunger, &hunger.to_variant());
            before_hunger.insert(key_id, hunger);
            let mut idle = false;
            if squirrel && sense.is_some() {
                let want = ddict(&store, &self.k.agents)
                    .and_then(|a| ddict(&a, &key))
                    .and_then(|e| e.get(&self.k.day))
                    .and_then(|v| object(&v))
                    .map_or_else(GString::new, |day| text(&day.get("_state")));
                idle = ["eat", "rest", "call"].iter().any(|&w| want == w);
                agent.set(&self.k.want, &want.to_variant());
            }
            // 덤불 자리는 GDScript(ecology/squirrel_bush.gd)가 골라 store["bush"] 에 둔다
            if squirrel {
                let bush = ddict(&store, &text_key("bush")).and_then(|b| ddict(&b, &key));
                if let Some((stand, at)) = bush.and_then(|b| Some((b.get("stand")?, b.get("at")?))) {
                    agent.set("bush_stand", &stand);
                    agent.set("bush_at", &at);
                }
            }
            if squirrel {
                before_by_id.set(&key, &agent.to_variant());
            }
            enriched.push(Mover {
                src: agent,
                reuse: !squirrel,
                id: key_id,
                species,
                pos: position.unwrap_or(V2::ZERO),
                turn_dt,
                home_id: dint(row, &self.k.home_cell_id, -1),
                hunger,
                food: Some(food),
                scheduled: true,
                idle,
            });
        }

        let input = StepIn { ways: &ways, minute: now, weather: &weather, held_ids: &held_ids, hunters: &hunters, sense, seed, hz };
        let moved = self.wander(enriched, &input);
        let k = &self.k;
        if activation.has_method("update_agent_position") {
            let update = StringName::from("update_agent_position");
            for m in &moved {
                activation.call(&update, &[m.id.to_variant(), gv(m.pos).to_variant()]);
            }
        }
        for m in &moved {
            if !before_hunger.contains_key(&m.id) {
                continue;
            }
            let mut d = VarDictionary::new();
            d.set(&k.minute, &now.to_variant());
            d.set(&k.hunger, &m.hunger.to_variant());
            d.set(&k.version, &plant_version.to_variant());
            appetites.set(&m.id.to_variant(), &d.to_variant());
        }

        let gone = |d: &mut VarDictionary| {
            for key in d.keys_array().iter_shared() {
                let here = key.get_type() == VariantType::INT && key.try_to::<i64>().is_ok_and(|i| active_ids.contains(&i));
                if !here {
                    let _ = d.remove(&key);
                }
            }
        };
        let mut stored_agents = dict_or_new(&store, &k.agents);
        gone(&mut appetites);
        gone(&mut food_cache);
        gone(&mut stored_agents);
        store.set(&k.agents, &stored_agents.to_variant());
        store.set(&k.appetites, &appetites.to_variant());
        gone(&mut food_minute);
        store.set(&k.food_minute, &food_minute.to_variant());
        store.set(&k.food_cache, &food_cache.to_variant());
        store.set(&k.diets, &diets.to_variant());

        for m in moved {
            if let Some(turn) = self.turns.get_mut(&m.id) {
                turn.last = Some((m.out, m.resting));
                turn.frozen = false;
            }
        }
        let mut out = VarArray::new();
        let mut squirrels = PackedInt32Array::new();
        for (id, _) in &agents {
            let Some(turn) = self.turns.get_mut(id) else {
                continue;
            };
            let Some((still, _)) = turn.last.as_mut() else {
                continue;
            };
            if !turns.contains_key(id) && !turn.frozen {
                let mut copy = still.duplicate_shallow();
                copy.set(&k.turn_still, &true.to_variant());
                copy.set(&k.moved_distance, &0.0.to_variant());
                copy.set(&k.delta, &Vector2::ZERO.to_variant());
                copy.set(&k.ate, &false.to_variant());
                *still = copy;
                turn.frozen = true;
            }
            if turn.squirrel {
                squirrels.push(i32::try_from(out.len()).unwrap_or(0));
            }
            out.push(&still.to_variant());
        }

        answer.set(&text_key("moved"), &out.to_variant());
        answer.set(&text_key("squirrels"), &squirrels.to_variant());
        answer.set(&text_key("before"), &before_by_id.to_variant());
        answer
    }
}
