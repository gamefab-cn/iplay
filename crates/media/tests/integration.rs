use prism_media::{
    captions::{export, format_srt, parse, Settings, Tools},
    quality::Mode,
    session::{Action, Config, Session},
};
use std::{
    env,
    path::PathBuf,
    thread,
    time::{Duration, Instant},
};

#[test]
fn timestamp_clipping_and_atomic_export() {
    let payload = br#"{"transcription":[
        {"offsets":{"from":2200,"to":6000},"text":"Second line"},
        {"offsets":{"from":-100,"to":1300},"text":" First line "},
        {"offsets":{"from":5100,"to":6000},"text":"Past the window"}
    ]}"#;
    let cues = parse(payload, 3600.0, 5.0).unwrap();
    assert_eq!(cues.len(), 2);
    assert_eq!((cues[0].start, cues[1].end), (3600.0, 3605.0));
    let temp = tempfile::tempdir().unwrap();
    let path = temp.path().join("iplay.srt");
    export(&path, &cues).unwrap();
    assert_eq!(std::fs::read_to_string(path).unwrap(), format_srt(&cues));
    assert!(format_srt(&cues).contains("01:00:02,200 --> 01:00:05,000"));
    assert!(parse(payload, f64::NAN, 5.0).is_err());
}

#[test]
#[ignore = "requires libmpv and a two-audio-track MKV fixture"]
fn native_playback_with_whisper() {
    let media = PathBuf::from(env::var_os("PRISM_TEST_MEDIA").unwrap());
    let test_asr = env::var_os("PRISM_TEST_MODEL").map(PathBuf::from);
    let tools = test_asr.as_ref().map(|_| Tools {
        ffmpeg: PathBuf::from(env::var_os("PRISM_TEST_FFMPEG").unwrap()),
        whisper: PathBuf::from(env::var_os("PRISM_TEST_WHISPER").unwrap()),
    });
    let shader = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../src-tauri/resources/shaders/ArtCNN_C4F16.glsl");
    let temp = tempfile::tempdir().unwrap();
    let second = temp.path().join("second.mkv");
    std::fs::copy(&media, &second).unwrap();
    let config = |tools| Config {
        library: env::var_os("PRISM_TEST_LIBMPV").map(PathBuf::from),
        wid: None,
        shader: shader.clone(),
        tools,
        null_output: true,
        library_state: Some(temp.path().join("playback.json")),
    };
    let player = Session::spawn(config(tools)).unwrap();
    assert!(player
        .dispatch(Action::OpenStream {
            url: "file:///tmp/a.mkv".into()
        })
        .is_err());
    assert!(player
        .dispatch(Action::Open {
            paths: vec![media.with_extension("missing")]
        })
        .is_err());
    player
        .dispatch(Action::Open {
            paths: vec![media, second],
        })
        .unwrap();
    wait(|| player.snapshot().audio.len() == 2);
    player.dispatch(Action::Toggle).unwrap();
    wait(|| player.snapshot().paused);
    assert!(player.snapshot().duration > 5.0);
    player.dispatch(Action::Audio { id: 2 }).unwrap();
    wait(|| {
        player
            .snapshot()
            .audio
            .iter()
            .any(|track| track.id == 2 && track.selected)
    });
    player.dispatch(Action::Seek { position: 1.0 }).unwrap();
    wait(|| (player.snapshot().position - 1.0).abs() < 0.6);
    player
        .dispatch(Action::Quality {
            mode: Mode::Detail,
            compare: Some(0.7),
        })
        .unwrap();
    assert_eq!(player.snapshot().compare, Some(0.7));
    if let Some(model) = test_asr {
        player
            .dispatch(Action::Captions {
                settings: Some(Settings {
                    model,
                    language: "en".into(),
                    translate: false,
                }),
            })
            .unwrap();
        wait(|| player.snapshot().cue_count > 0);
        let cues = player.transcript(0, 100);
        assert!(format_srt(&cues).contains("fellow Americans"), "{cues:?}");
        player.dispatch(Action::Seek { position: 8.0 }).unwrap();
        player.dispatch(Action::Audio { id: 1 }).unwrap();
        wait(|| {
            player
                .snapshot()
                .audio
                .iter()
                .any(|track| track.id == 1 && track.selected)
        });
        assert!(!player
            .transcript(0, 100)
            .iter()
            .any(|cue| cue.text.contains("fellow Americans")));
        player
            .dispatch(Action::Captions { settings: None })
            .unwrap();
    }
    player.dispatch(Action::Next).unwrap();
    wait(|| player.snapshot().active == Some(1) && player.snapshot().seekable);
    player.dispatch(Action::Seek { position: 4.0 }).unwrap();
    wait(|| (player.snapshot().position - 4.0).abs() < 0.5);
    drop(player);

    let restored = Session::spawn(config(None)).unwrap();
    assert_eq!(restored.snapshot().queue.len(), 2);
    assert_eq!(restored.snapshot().active, Some(1));
    assert!(restored.snapshot().paused);
    restored.dispatch(Action::Toggle).unwrap();
    wait(|| (restored.snapshot().position - 4.0).abs() < 0.8);
}

fn wait(mut ready: impl FnMut() -> bool) {
    let until = Instant::now() + Duration::from_secs(18);
    while !ready() {
        assert!(Instant::now() < until, "operation timed out");
        thread::sleep(Duration::from_millis(75));
    }
}
