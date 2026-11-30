require "spec"
require "garnet-engine"
require "garnet-engine/default_plugins"
require "garnet-text-harfbuzz"
require "harfbuzz/testing"
require "../hud"

private record RelaySample, paddle_x : Float32, hits : Int32, flash : Float32, voices : Int32, restarts : Int32

describe Relay::Game do
  it "moves the paddle from actions, returns the puck with a flash and a voice, and restarts from the UI" do
    world = Garnet::World.new(fixed_seconds: Relay::STEP)
    world.add_resource(Garnet::Scene::Screen.new(680, 540, 1))
    world.add_plugins(Garnet::DefaultPlugins.headless(project_dir: File.expand_path("..", __DIR__)))
    rendering = world.add_plugin(Garnet::App::Rendering.new)
    world.add_plugin(Garnet::Audio::Plugin.new(device: false))
    world.add_plugin(Relay::Game.new)
    font = Garnet::Text::HarfBuzzFont.load(Garnet::Content::FileSource.new(HarfBuzz::Testing::SANS))
    world.add_plugin(Relay::Hud.new(Garnet::Text::FontFamily.new([font.as(Garnet::Text::Font)])))
    tape = Garnet::Input::Tape.build do |script|
      script.press(Garnet::Input::Key::Right).wait(4).release(Garnet::Input::Key::Right)
      script.wait(195).tap(Garnet::Input::Key::Tab).wait.tap(Garnet::Input::Key::Enter)
    end
    world.add_plugin(Garnet::App::Capture.new(frames: 206, tape: tape))

    samples = [] of RelaySample
    voices = restarts = 0
    world.schedule.add(:render, name: "spec.sample") do |w, _|
      voices += w.events(Garnet::Audio::CueFinished).count(&.kind.finished?)
      restarts += w.events(Relay::Restarted).size
      flash = 0_f32
      w.query(Relay::Flash, Relay::Paddle) { |_, f, _| flash = f.value }
      samples << RelaySample.new(Relay::Game.paddle_x(w), w.resource(Relay::Score).hits, flash, voices, restarts)
    end
    world.driver = Garnet::HeadlessDriver.new(frames: 300)
    world.run

    samples.size.should eq(206)
    samples[5].paddle_x.should be > samples[0].paddle_x
    samples[20].paddle_x.should eq(samples[5].paddle_x)
    hit = samples.index! { |sample| sample.hits == 1 }
    hit.should be < 150
    samples[hit].flash.should be > 0.9_f32
    samples[hit + 40].flash.should eq(0_f32)
    samples[hit + 20].voices.should be > 0
    samples[198].restarts.should eq(0)
    samples[198].hits.should be > 0
    samples.last.restarts.should eq(1)
    samples.last.hits.should eq(0)
    rendering.last_frame.not_nil!.drawing.size.should be > 1
  end
end
