# Relay desktop entry point. `--smoke` replays a scripted session through
# `App::Capture` and checks a return, a finished voice and a UI restart.
require "garnet-engine/desktop"
require "garnet-text-system"
require "./hud"
require "./smoke"

{% if flag?(:win32) %}
  # Initialize DbgHelp for backtraces now, on the main thread. Crystal
  # 1.19.1 does it lazily at the first `raise`; if that first raise is on
  # the audio thread (no output device) while lavapipe is starting, the lazy
  # initialization can fail and recurse until the thread's stack overflows.
  Exception::CallStack.load_debug_info
{% end %}

smoke = ARGV.includes?("--smoke")

world = Garnet::World.new(fixed_seconds: Relay::STEP)
world.add_plugins(
  Garnet::DefaultPlugins.new(
    project_dir: __DIR__,
    title: "Garnet • Relay",
    width: 680,
    height: 540,
    clear_color: Relay::DEEP,
    capture_from_env: !smoke,
  )
)
# The smoke run mixes on the world thread, one frame of samples per frame.
world.add_plugin(Garnet::Audio::Plugin.new(device: smoke ? false : nil))
world.add_plugin(Relay::Game.new)
world.add_plugin(Relay::Hud.new(Garnet::Text.system_family))
world.add_plugin(Relay::Smoke.new(ENV["GARNET_CAPTURE_DIR"]?)) if smoke
world.run
