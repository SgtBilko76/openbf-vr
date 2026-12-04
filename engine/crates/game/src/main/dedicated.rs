//! `game --dedicated [flags]`: a persistent, headless dedicated server for
//! OpenBF VR. It keeps a lobby open, starts a round when enough players join,
//! and rotates through a map list after each round ends.
//!
//! The host's own slot 0 is a standing player (neutral pad, no input); the
//! real players are the connected guests (Quest headsets). All peers run the
//! sim in lockstep; the server coordinates the gate, runs the sim headless,
//! and manages the lobby + map rotation.
//!
//!   --dedicated [--port P] [--maps m1,m2,...] [--mode M] [--min-players N]
//!               [--teams a,b] [--linger S] [--name NAME]
//!               [--assets DIR] [--missions DIR]
//!
//! Defaults: port 23000, every baked map in rotation (sorted), mode `con`,
//! minimum 2 players, linger 8 s between rounds.

use anyhow::{bail, Context, Result};
use game::netplay::{HumanSeat, Link, Mode, Notice, Peer, RoundSetup};
use net::{HostConfig, HostCore, NetSession, UdpTransport};
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

const FRAME: Duration = Duration::from_micros(16_667);
const STATUS_EVERY: Duration = Duration::from_secs(2);

struct Args {
    port: u16,
    maps: Vec<String>,
    mode: String,
    teams: Option<[String; 2]>,
    min_players: usize,
    linger: f64,
    name: String,
    assets: PathBuf,
    missions: PathBuf,
}

fn parse(args: &[String]) -> Result<Args> {
    let mut a = Args {
        port: 23000,
        maps: Vec::new(),
        mode: "con".into(),
        teams: None,
        min_players: 2,
        linger: 8.0,
        name: "OpenBF Server".into(),
        assets: "assets_baked".into(),
        missions: "missions".into(),
    };
    let mut it = args.iter();
    while let Some(f) = it.next() {
        let mut val = || it.next().with_context(|| format!("{f} <value>"));
        match f.as_str() {
            "--port" => a.port = val()?.parse()?,
            "--maps" => {
                let v = val()?;
                a.maps = v
                    .split(',')
                    .map(|s| s.trim().to_string())
                    .filter(|s| !s.is_empty())
                    .collect();
            }
            "--mode" => a.mode = val()?.clone(),
            "--teams" => {
                let v = val()?;
                let (x, y) = v.split_once(',').context("--teams a,b")?;
                a.teams = Some([x.trim().into(), y.trim().into()]);
            }
            "--min-players" => a.min_players = val()?.parse()?,
            "--linger" => a.linger = val()?.parse()?,
            "--name" => a.name = val()?.clone(),
            "--assets" => a.assets = val()?.into(),
            "--missions" => a.missions = val()?.into(),
            other => bail!("unknown flag: {other}"),
        }
    }
    Ok(a)
}

/// Discover the baked maps (subdirectories of `assets`), sorted.
fn discover_maps(assets: &Path) -> Result<Vec<String>> {
    let mut maps = Vec::new();
    for entry in std::fs::read_dir(assets)
        .with_context(|| format!("read {}", assets.display()))?
    {
        let entry = entry?;
        if entry.file_type()?.is_dir() {
            if let Some(name) = entry.file_name().to_str() {
                maps.push(name.to_string());
            }
        }
    }
    maps.sort();
    Ok(maps)
}

/// Scenes by map key, loaded once each.
#[derive(Default)]
struct Scenes(BTreeMap<String, game::assets::Scene>);

impl Scenes {
    fn get(&mut self, assets: &Path, map: &str, mode: &str) -> Result<&game::assets::Scene> {
        if !self.0.contains_key(map) {
            let dir = assets.join(map);
            let (scene, load) = game::assets::load_battle_scene(&dir, mode)
                .with_context(|| format!("load {}", dir.display()))?;
            if let Some((path, Err(error))) = load.common {
                bail!("common assets at {} unreadable: {error:#}", path.display());
            }
            self.0.insert(map.to_owned(), scene);
        }
        Ok(&self.0[map])
    }
}

/// One round's walk and feed, and its dev-only session stats.
struct Round {
    walk: game::walk::WalkSim,
    feed: game::event_feed::EventFeed,
    stats: Option<game::session_stats::SessionStats>,
}

impl Round {
    fn finish(&mut self) {
        if let Some(s) = self.stats.as_mut() {
            let reason = if self.walk.sim.outcome.is_some() {
                "outcome"
            } else {
                "quit"
            };
            if let Some(p) = s.write(&self.walk, self.feed.round(), Some(&self.feed), reason) {
                println!("session stats: wrote {}", p.display());
            }
        }
    }
}

fn build(scenes: &mut Scenes, a: &Args, setup: &RoundSetup, local: u8) -> Result<Round> {
    let started = Instant::now();
    let scene = scenes.get(&a.assets, &setup.map, &setup.mode)?;
    let walk = super::round_setup::build_round(scene, setup, &a.missions, &a.assets, local)?;
    let feed =
        game::event_feed::EventFeed::for_walk(&a.assets, &scene.manifest.source_game, &walk);
    let stats = game::session_stats::ENABLED.then(|| {
        let info = game::session_stats::RoundInfo {
            map: setup.map.clone(),
            mode: setup.mode.clone(),
            source_game: scene.manifest.source_game.clone(),
            seed: setup.seed,
            role: if local == 0 { "server" } else { "guest" }.into(),
            local_slot: local,
            ..Default::default()
        };
        game::session_stats::SessionStats::start(info, &walk, game::session_stats::dir())
    });
    println!(
        "round built: {} {} in {:.1} s, static digest {:016x}",
        setup.map,
        setup.mode,
        started.elapsed().as_secs_f64(),
        walk.sim.static_digest()
    );
    Ok(Round { walk, feed, stats })
}

/// Steps one frame with a neutral pad (the server's slot 0 stands still).
fn play<L: Link>(peer: &mut Peer, link: &mut L, round: &mut Option<Round>, dt: f64) {
    if let Some(r) = round.as_mut() {
        let pads: Vec<_> = (0..peer.local_count())
            .map(|_k| core::sim::PadState::default())
            .collect();
        let stats = &mut r.stats;
        peer.frame_locals(
            link,
            dt,
            &pads,
            &mut r.walk,
            Some(&mut r.feed),
            |walk, _, _| {
                if let Some(s) = stats.as_mut() {
                    s.tick(walk);
                }
            },
        );
    }
}

/// The dedicated server's main loop: a persistent lobby with map rotation.
pub(super) fn host(args: &[String]) -> Result<()> {
    let a = parse(args)?;
    let maps = if a.maps.is_empty() {
        discover_maps(&a.assets)?
    } else {
        a.maps.clone()
    };
    anyhow::ensure!(
        !maps.is_empty(),
        "no maps found in {}",
        a.assets.display()
    );

    let transport =
        UdpTransport::host(a.port).with_context(|| format!("bind UDP port {}", a.port))?;
    let mut profile = super::net_soak::scripted_profile(0);
    profile.name = a.name.clone();
    let mut config = HostConfig::new(game::netplay::build_id(), profile.name.clone());
    config.profile = profile.encode();
    let mut link: NetSession<HostCore> = NetSession::host(config, transport);
    let mut peer = Peer::host();
    let mut scenes = Scenes::default();

    let mut rotation = 0usize;
    let mut round: Option<Round> = None;
    let mut started_at: Option<Instant> = None;
    let mut ended_at: Option<Instant> = None;
    let mut last = Instant::now();
    let mut status = Instant::now();
    let mut rounds_played = 0;

    println!(
        "dedicated server: {} maps in rotation, mode {}, min {} players, UDP port {} (build {})",
        maps.len(),
        a.mode,
        a.min_players,
        a.port,
        game::netplay::build_id()
    );
    println!("maps: {}", maps.join(", "));

    loop {
        let notices = peer.poll(&mut link);
        for n in &notices {
            match n {
                Notice::Load { .. } => {}
                other => println!("net: {other:?}"),
            }
        }

        let guests = peer.guests().len();

        // Lobby: no round, not in the linger, enough guests → start a round.
        if round.is_none() && ended_at.is_none() && guests >= a.min_players {
            let map = maps[rotation % maps.len()].clone();
            let source_game = scenes
                .get(&a.assets, &map, &a.mode)?
                .manifest
                .source_game
                .clone();
            let armies = a
                .teams
                .clone()
                .unwrap_or_else(|| super::net_soak::default_armies(&source_game));
            let mut setup = RoundSetup::instant_action(
                &map,
                &a.mode,
                armies,
                &ui::shell::SessionOptions::default(),
                &game::profile::Profile::default(),
            );
            // The server's slot 0 (a standing player, no input).
            setup.humans.push(HumanSeat {
                slot: 0,
                name: profile.name.clone(),
                team: None,
                cheats: 0,
                profile: profile.clone(),
            });
            for (slot, g) in peer.guests() {
                setup.humans.push(HumanSeat {
                    slot: *slot,
                    name: g.name.clone(),
                    team: None,
                    cheats: 0,
                    profile: g.profile.clone(),
                });
            }
            let bytes = peer.host_load(&mut link, &setup);
            let setup = RoundSetup::decode(&bytes)?;
            let mut r = build(&mut scenes, &a, &setup, 0)?;
            peer.round_built(&mut link, &mut r.walk);
            round = Some(r);
            last = Instant::now();
            println!("round started: map {map}, {guests} guests");
        }

        // Playing: mark the start.
        if started_at.is_none() && peer.mode() == Mode::Playing {
            started_at = Some(Instant::now());
        }

        // Step the sim.
        let dt = last.elapsed().as_secs_f64();
        last = Instant::now();
        play(&mut peer, &mut link, &mut round, dt);

        // Round end: the outcome is set → end for everyone.
        if ended_at.is_none()
            && round
                .as_ref()
                .is_some_and(|r| r.walk.sim.outcome.is_some())
        {
            Link::host(&mut link, net::HostCommand::EndRound);
            ended_at = Some(Instant::now());
            rounds_played += 1;
            rotation += 1;
            let outcome = round.as_ref().and_then(|r| r.walk.sim.outcome);
            println!(
                "round {rounds_played} ended: outcome {outcome:?}; next map: {}",
                maps[rotation % maps.len()]
            );
        }

        // After the linger, drop the round (back to the lobby).
        if let Some(t) = ended_at {
            if t.elapsed().as_secs_f64() >= a.linger {
                if let Some(r) = round.as_mut() {
                    r.finish();
                }
                round = None;
                started_at = None;
                ended_at = None;
                last = Instant::now();
                println!("back to lobby (rounds played: {rounds_played})");
            }
        }

        // Status line.
        if status.elapsed() >= STATUS_EVERY {
            status = Instant::now();
            let s = link.stats();
            let pings: Vec<String> = s
                .peers
                .iter()
                .map(|p| {
                    format!("{}:{:.0}ms{}", p.slot, p.rtt_ms, if p.trouble { "!" } else { "" })
                })
                .collect();
            let state = if round.is_none() {
                "lobby"
            } else if ended_at.is_some() {
                "ended"
            } else {
                "playing"
            };
            println!(
                "[{state}] tick {} | guests [{}] | hash {} desyncs {}",
                peer.next_tick(),
                pings.join(" "),
                peer.stats.hash_reports,
                peer.stats.desyncs,
            );
        }

        std::thread::sleep(FRAME.saturating_sub(last.elapsed()));
    }
}
