//! The Pokémon Center PC's screen (esp32/core/src/screen.rs) as a screensaver:
//! one box of the save the DSi last sent to link/server.py, on every monitor,
//! until a key, a click, a touch or a move of the mouse.
//!
//!   tamapoke-pc-screen [--box N] [--save FILE] [--pack DIR]
//!   tamapoke-pc-screen --check          # say what it would show, and exit

use smithay_client_toolkit::{
    compositor::{CompositorHandler, CompositorState},
    delegate_compositor, delegate_keyboard, delegate_layer, delegate_output, delegate_pointer, delegate_registry,
    delegate_seat, delegate_shm, delegate_touch,
    output::{OutputHandler, OutputState},
    reexports::{
        calloop::{
            timer::{TimeoutAction, Timer},
            EventLoop,
        },
        calloop_wayland_source::WaylandSource,
        client::{
            globals::registry_queue_init,
            protocol::{wl_keyboard, wl_output, wl_pointer, wl_seat, wl_shm, wl_surface, wl_touch},
            Connection, QueueHandle,
        },
    },
    registry::{ProvidesRegistryState, RegistryState},
    registry_handlers,
    seat::{
        keyboard::{KeyEvent, KeyboardHandler, Keysym, Modifiers},
        pointer::{PointerEvent, PointerEventKind, PointerHandler},
        touch::TouchHandler,
        Capability, SeatHandler, SeatState,
    },
    shell::{
        wlr_layer::{Anchor, KeyboardInteractivity, Layer, LayerShell, LayerShellHandler, LayerSurface, LayerSurfaceConfigure},
        WaylandSurface,
    },
    shm::{slot::SlotPool, Shm, ShmHandler},
};
use std::{
    path::PathBuf,
    sync::Arc,
    time::{Duration, Instant, SystemTime},
};
use tamapoke_link_core::{
    pak::Pak,
    router::Pack,
    savefile::Save,
    screen::{self, Arrows, Boxes, CrtFilter},
};

/// 30 a second: the icons' poses last exactly five.
const FRAME: Duration = Duration::from_nanos(1_000_000_000 / 30);
/// Logical pixels the mouse has to travel to count as a person.
const MOVED: f64 = 8.0;

/// The box on the screen, read again whenever the save file changes.
struct Pc {
    save: PathBuf,
    pack: Pack,
    at: usize,
    boxes: Boxes,
    seen: Option<SystemTime>,
    note: Option<String>,
    crt: CrtFilter,
    px: Vec<u16>,
}

impl Pc {
    fn new(save: PathBuf, pack: PathBuf, at: usize) -> Pc {
        let icons = Pak::open(&pack.join("icons.pak"));
        let (mut pack, _) = Pack::open(&pack);
        // the game's box icons (tools/box_icons.py) instead of the watch's sprites
        if let Ok(icons) = icons {
            pack.sprites = Some(Arc::new(icons));
        }
        let mut pc = Pc {
            save,
            pack,
            at,
            boxes: Boxes::new(vec![], at),
            seen: None,
            note: None,
            crt: CrtFilter::new(),
            px: vec![0; screen::W * screen::H],
        };
        pc.reload();
        pc
    }

    fn reload(&mut self) {
        let when = std::fs::metadata(&self.save).and_then(|m| m.modified()).ok();
        if when.is_some() && when == self.seen {
            return;
        }
        self.seen = when;
        let Some(_) = when else {
            self.note = Some("Open TamaPoke Link on the DSi: your boxes show here.".into());
            return;
        };
        match std::fs::read(&self.save).map_err(|e| e.to_string()).and_then(|b| Save::new(b).map_err(|e| e.0)) {
            Ok(sv) => {
                let views = screen::box_views(&sv, self.pack.tables.as_ref());
                let at = self.at.min(views.len().saturating_sub(1));
                self.boxes = Boxes::new(views, at);
                self.boxes.load(self.pack.sprites.as_deref(), || true);
                self.note = None;
            }
            // keep showing the last good box, if there is one
            Err(e) => self.note = Some(e),
        }
    }

    /// Draw the picture at `ms`; false when it is the same as before.
    fn render(&mut self, ms: u64) -> bool {
        let before = self.px.clone();
        match (self.boxes.view(), &self.note) {
            (Some(v), _) => screen::render_box(&mut self.px, v, self.boxes.sprites(), Arrows::default(), ms),
            (None, note) => {
                let text = note.as_deref().unwrap_or("This save has no boxes.");
                screen::render_message(&mut self.px, "TamaPoke Link", &screen::wrap(text, 250));
            }
        }
        screen::crt_on(&mut self.px, ms);
        self.crt.apply(&mut self.px);
        self.px != before
    }
}

struct Screen {
    output: wl_output::WlOutput,
    layer: LayerSurface,
    size: Option<(usize, usize)>,
}

struct App {
    registry: RegistryState,
    seats: SeatState,
    outputs: OutputState,
    compositor: CompositorState,
    shell: LayerShell,
    shm: Shm,
    pool: SlotPool,
    screens: Vec<Screen>,
    keyboard: Option<wl_keyboard::WlKeyboard>,
    pointer: Option<wl_pointer::WlPointer>,
    touch: Option<wl_touch::WlTouch>,
    rested: Option<(wl_surface::WlSurface, (f64, f64))>,
    pc: Pc,
    start: Instant,
    frame: u64,
    done: bool,
}

impl App {
    fn cover(&mut self, qh: &QueueHandle<App>, output: wl_output::WlOutput) {
        if self.screens.iter().any(|s| s.output == output) {
            return;
        }
        let surface = self.compositor.create_surface(qh);
        let layer = self.shell.create_layer_surface(qh, surface, Layer::Overlay, Some("tamapoke-pc-screen"), Some(&output));
        layer.set_anchor(Anchor::all());
        layer.set_exclusive_zone(-1);
        layer.set_keyboard_interactivity(KeyboardInteractivity::Exclusive);
        layer.commit();
        self.screens.push(Screen { output, layer, size: None });
    }

    fn tick(&mut self) {
        if self.frame % 60 == 0 {
            self.pc.reload();
        }
        self.frame += 1;
        if !self.pc.render(self.start.elapsed().as_millis() as u64) {
            return; // a monitor that opens later draws itself in configure
        }
        for i in 0..self.screens.len() {
            self.draw(i);
        }
    }

    /// The 320x240 picture in the middle, as large as whole pixels allow, on black.
    fn draw(&mut self, i: usize) {
        let Some((w, h)) = self.screens[i].size else { return };
        let Ok((buffer, bytes)) = self.pool.create_buffer(w as i32, h as i32, w as i32 * 4, wl_shm::Format::Xrgb8888) else {
            return;
        };
        bytes.fill(0);
        let k = (w / screen::W).min(h / screen::H).max(1);
        let (pw, ph) = ((screen::W * k).min(w), (screen::H * k).min(h));
        let (x0, y0) = ((w - pw) / 2, (h - ph) / 2);
        for sy in 0..ph.div_ceil(k) {
            let first = ((y0 + sy * k) * w + x0) * 4;
            let row = &mut bytes[first..first + pw * 4];
            for (x, out) in row.chunks_exact_mut(4).enumerate() {
                let p = self.pc.px[sy * screen::W + x / k];
                let (r, g, b) = (p >> 11, p >> 5 & 63, p & 31);
                out.copy_from_slice(&[(b << 3 | b >> 2) as u8, (g << 2 | g >> 4) as u8, (r << 3 | r >> 2) as u8, 255]);
            }
            for n in 1..k.min(ph - sy * k) {
                bytes.copy_within(first..first + pw * 4, first + n * w * 4);
            }
        }
        let surface = self.screens[i].layer.wl_surface();
        surface.damage_buffer(0, 0, w as i32, h as i32);
        if buffer.attach_to(surface).is_ok() {
            surface.commit();
        }
    }
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let arg = |k: &str| args.iter().position(|a| a == k).and_then(|i| args.get(i + 1)).cloned();
    let share = PathBuf::from(std::env::var("HOME").expect("HOME")).join(".local/share");
    let save = arg("--save").map(PathBuf::from).unwrap_or_else(|| share.join("tamapoke-link/ds-save.sav"));
    let pack = arg("--pack").map(PathBuf::from).unwrap_or_else(|| share.join("tamapoke-pc-screen/pack"));
    let at = arg("--box").map(|n| n.parse::<usize>().ok().filter(|n| *n > 0).expect("--box N, from 1")).unwrap_or(1) - 1;
    let pc = Pc::new(save, pack, at);

    if args.iter().any(|a| a == "--check") {
        println!("save: {}", pc.save.display());
        println!("tables: {}, sprites: {}", pc.pack.tables.is_some(), pc.pack.sprites.as_ref().map_or(0, |s| s.len()));
        if let Some(n) = &pc.note {
            println!("message: {n}");
        }
        if let Some(v) = pc.boxes.view() {
            println!("box {}: {} ({}), {} Pokémon, {} with a sprite", at + 1, v.name, v.trainer,
                     v.slots.iter().flatten().count(), pc.boxes.sprites().iter().flatten().count());
        }
        return;
    }

    let conn = Connection::connect_to_env().expect("no Wayland session");
    let (globals, queue) = registry_queue_init::<App>(&conn).expect("Wayland registry");
    let qh = queue.handle();
    let mut events: EventLoop<App> = EventLoop::try_new().expect("event loop");
    WaylandSource::new(conn, queue).insert(events.handle()).expect("Wayland source");
    let shm = Shm::bind(&globals, &qh).expect("wl_shm");
    let pool = SlotPool::new(1920 * 1080 * 4 * 2, &shm).expect("shared memory");
    let mut app = App {
        registry: RegistryState::new(&globals),
        seats: SeatState::new(&globals, &qh),
        outputs: OutputState::new(&globals, &qh),
        compositor: CompositorState::bind(&globals, &qh).expect("wl_compositor"),
        shell: LayerShell::bind(&globals, &qh).expect("the compositor has no layer shell"),
        shm,
        pool,
        screens: vec![],
        keyboard: None,
        pointer: None,
        touch: None,
        rested: None,
        pc,
        start: Instant::now(),
        frame: 0,
        done: false,
    };
    events
        .handle()
        .insert_source(Timer::immediate(), |due, _, app: &mut App| {
            app.tick();
            TimeoutAction::ToInstant((due + FRAME).max(Instant::now()))
        })
        .expect("timer");
    while !app.done {
        if events.dispatch(None, &mut app).is_err() {
            break; // the compositor went away
        }
    }
}

impl CompositorHandler for App {
    fn scale_factor_changed(&mut self, _: &Connection, _: &QueueHandle<Self>, _: &wl_surface::WlSurface, _: i32) {}
    fn transform_changed(&mut self, _: &Connection, _: &QueueHandle<Self>, _: &wl_surface::WlSurface, _: wl_output::Transform) {}
    fn frame(&mut self, _: &Connection, _: &QueueHandle<Self>, _: &wl_surface::WlSurface, _: u32) {}
    fn surface_enter(&mut self, _: &Connection, _: &QueueHandle<Self>, _: &wl_surface::WlSurface, _: &wl_output::WlOutput) {}
    fn surface_leave(&mut self, _: &Connection, _: &QueueHandle<Self>, _: &wl_surface::WlSurface, _: &wl_output::WlOutput) {}
}

impl OutputHandler for App {
    fn output_state(&mut self) -> &mut OutputState {
        &mut self.outputs
    }
    fn new_output(&mut self, _: &Connection, qh: &QueueHandle<Self>, o: wl_output::WlOutput) {
        self.cover(qh, o);
    }
    fn update_output(&mut self, _: &Connection, _: &QueueHandle<Self>, _: wl_output::WlOutput) {}
    fn output_destroyed(&mut self, _: &Connection, _: &QueueHandle<Self>, o: wl_output::WlOutput) {
        self.screens.retain(|s| s.output != o);
    }
}

impl LayerShellHandler for App {
    fn closed(&mut self, _: &Connection, _: &QueueHandle<Self>, layer: &LayerSurface) {
        self.screens.retain(|s| &s.layer != layer);
    }
    fn configure(&mut self, _: &Connection, _: &QueueHandle<Self>, layer: &LayerSurface, c: LayerSurfaceConfigure, _: u32) {
        if let Some(i) = self.screens.iter().position(|s| &s.layer == layer) {
            let (w, h) = c.new_size;
            if w > 0 && h > 0 {
                self.screens[i].size = Some((w as usize, h as usize));
                self.draw(i);
            }
        }
    }
}

impl SeatHandler for App {
    fn seat_state(&mut self) -> &mut SeatState {
        &mut self.seats
    }
    fn new_seat(&mut self, _: &Connection, _: &QueueHandle<Self>, _: wl_seat::WlSeat) {}
    fn new_capability(&mut self, _: &Connection, qh: &QueueHandle<Self>, seat: wl_seat::WlSeat, cap: Capability) {
        match cap {
            Capability::Keyboard if self.keyboard.is_none() => self.keyboard = self.seats.get_keyboard(qh, &seat, None).ok(),
            Capability::Pointer if self.pointer.is_none() => self.pointer = self.seats.get_pointer(qh, &seat).ok(),
            Capability::Touch if self.touch.is_none() => self.touch = self.seats.get_touch(qh, &seat).ok(),
            _ => {}
        }
    }
    fn remove_capability(&mut self, _: &Connection, _: &QueueHandle<Self>, _: wl_seat::WlSeat, cap: Capability) {
        match cap {
            Capability::Keyboard => drop(self.keyboard.take().map(|k| k.release())),
            Capability::Pointer => drop(self.pointer.take().map(|p| p.release())),
            Capability::Touch => drop(self.touch.take().map(|t| t.release())),
            _ => {}
        }
    }
    fn remove_seat(&mut self, _: &Connection, _: &QueueHandle<Self>, _: wl_seat::WlSeat) {}
}

impl KeyboardHandler for App {
    // keys already held as it opens (the shortcut that started it) come here and don't count
    fn enter(&mut self, _: &Connection, _: &QueueHandle<Self>, _: &wl_keyboard::WlKeyboard, _: &wl_surface::WlSurface, _: u32, _: &[u32], _: &[Keysym]) {}
    fn leave(&mut self, _: &Connection, _: &QueueHandle<Self>, _: &wl_keyboard::WlKeyboard, _: &wl_surface::WlSurface, _: u32) {}
    fn press_key(&mut self, _: &Connection, _: &QueueHandle<Self>, _: &wl_keyboard::WlKeyboard, _: u32, _: KeyEvent) {
        self.done = true;
    }
    fn release_key(&mut self, _: &Connection, _: &QueueHandle<Self>, _: &wl_keyboard::WlKeyboard, _: u32, _: KeyEvent) {}
    fn update_modifiers(&mut self, _: &Connection, _: &QueueHandle<Self>, _: &wl_keyboard::WlKeyboard, _: u32, _: Modifiers, _: u32) {}
}

impl PointerHandler for App {
    fn pointer_frame(&mut self, _: &Connection, _: &QueueHandle<Self>, pointer: &wl_pointer::WlPointer, events: &[PointerEvent]) {
        for e in events {
            match e.kind {
                PointerEventKind::Enter { serial } => {
                    pointer.set_cursor(serial, None, 0, 0);
                    // crossing to another monitor is a move; the first enter isn't
                    if self.rested.as_ref().is_some_and(|(s, _)| s != &e.surface) {
                        self.done = true;
                    }
                    self.rested = Some((e.surface.clone(), e.position));
                }
                PointerEventKind::Motion { .. } => {
                    if let Some((_, (x, y))) = self.rested {
                        self.done |= (e.position.0 - x).hypot(e.position.1 - y) > MOVED;
                    }
                }
                PointerEventKind::Press { .. } | PointerEventKind::Axis { .. } => self.done = true,
                _ => {}
            }
        }
    }
}

impl TouchHandler for App {
    fn down(&mut self, _: &Connection, _: &QueueHandle<Self>, _: &wl_touch::WlTouch, _: u32, _: u32, _: wl_surface::WlSurface, _: i32, _: (f64, f64)) {
        self.done = true;
    }
    fn up(&mut self, _: &Connection, _: &QueueHandle<Self>, _: &wl_touch::WlTouch, _: u32, _: u32, _: i32) {}
    fn motion(&mut self, _: &Connection, _: &QueueHandle<Self>, _: &wl_touch::WlTouch, _: u32, _: i32, _: (f64, f64)) {}
    fn shape(&mut self, _: &Connection, _: &QueueHandle<Self>, _: &wl_touch::WlTouch, _: i32, _: f64, _: f64) {}
    fn orientation(&mut self, _: &Connection, _: &QueueHandle<Self>, _: &wl_touch::WlTouch, _: i32, _: f64) {}
    fn cancel(&mut self, _: &Connection, _: &QueueHandle<Self>, _: &wl_touch::WlTouch) {}
}

impl ShmHandler for App {
    fn shm_state(&mut self) -> &mut Shm {
        &mut self.shm
    }
}

impl ProvidesRegistryState for App {
    fn registry(&mut self) -> &mut RegistryState {
        &mut self.registry
    }
    registry_handlers![OutputState, SeatState];
}

delegate_compositor!(App);
delegate_output!(App);
delegate_shm!(App);
delegate_seat!(App);
delegate_keyboard!(App);
delegate_pointer!(App);
delegate_touch!(App);
delegate_layer!(App);
delegate_registry!(App);
