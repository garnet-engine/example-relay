require "./game"

module Relay
  # A scripted session: no movement for 108 frames (the puck falls onto the
  # paddle), then Tab and Enter press the Restart button through the UI.
  # Fails the run unless the puck was returned, a voice finished and the UI
  # restarted the game.
  class Smoke
    include Plugin

    FRAMES = 114
    SHOTS  = [1, 30, 60, 100, 108]
    TAPE   = Input::Tape.build do |script|
      script.wait(108)
      script.tap(Key::Tab).wait.tap(Key::Enter)
    end

    class Metrics
      property returns = 0
      property voices = 0
      property restarts = 0
    end

    def initialize(@directory : String? = nil)
    end

    def build(world : World) : Nil
      world.resource(Metrics) { Metrics.new }
      capture = world.add_plugin(App::Capture.new(frames: FRAMES, tape: TAPE, directory: @directory, shots: SHOTS))
      world.schedule.add(:update, name: "relay.smoke") do |w, _|
        metrics = w.resource(Metrics)
        metrics.returns += w.events(Returned).size
        metrics.restarts += w.events(Restarted).size
        metrics.voices += w.events(Audio::CueFinished).count(&.kind.finished?)
      end
      capture.on_finish do |w|
        metrics = w.resource(Metrics)
        hits = w.resource(Score).hits
        unless metrics.returns > 0 && metrics.voices > 0 && metrics.restarts == 1 && hits == 0
          raise "Relay smoke recorded #{metrics.returns} returns, #{metrics.voices} finished voices and #{metrics.restarts} restarts (hits now #{hits})"
        end
        puts "Presented #{capture.count} frames, scored #{metrics.returns} returns, finished #{metrics.voices} voices, restarted through UI"
      end
    end
  end
end
