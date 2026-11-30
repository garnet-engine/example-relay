require "garnet-ui/plugin"
require "./game"

module Relay
  # Title, score and the Restart button, drawn by `UI::Plugin` above the field.
  class Hud
    include Plugin

    struct StatusLabel < Component
    end

    def initialize(@family : Garnet::Text::FontFamily)
    end

    def build(world : World) : Nil
      root = UI::Widgets.panel(UI::Style.new(layout: Layout::Style.new(padding: 18_f32, gap: 5_f32)))
      top = UI::Widgets.panel(UI::Style.new(layout: Layout::Style.new(direction: :row, justify: :space_between, gap: 14_f32)))
      top << UI::Widgets.label(label("Relay", 24))
      restart = UI::Widgets.button(label("Restart", 14), UI::Style.new(
        layout: Layout::Style.new(width: Layout::Length.points(106), height: Layout::Length.points(36), padding: 8_f32),
        background: TEAL, clip: true))
      restart[UI::Interactive].state.on_click_emit(Restart.new)
      top << restart
      root << top

      status = UI::Widgets.label(label(caption(0, 0), 15))
      status << StatusLabel.new
      root << status
      root << UI::Widgets.label(label("Move with ← / → and keep the puck in play.", 14), UI::Style.new(
        layout: Layout::Style.new(absolute: true, x: 18_f32, y: 74_f32)))

      world.add_plugin(UI::Plugin.new(root))
      world.adopt(root)
      family = @family
      world.schedule.add(:update, 100, name: "relay.hud") do |w, _|
        changed = !w.events(Returned).empty?
        changed = !w.events(Missed).empty? || changed
        changed = !w.events(Restarted).empty? || changed
        if changed
          score = w.resource(Score)
          text = "Returns #{score.hits}    Misses #{score.misses}"
          w.query(StatusLabel) do |entity, _|
            entity << UI::Caption.new(UI::Label.new(text, family, 15))
          end
        end
      end
    end

    private def caption(hits : Int32, misses : Int32) : String
      "Returns #{hits}    Misses #{misses}"
    end

    private def label(text : String, size : Number) : UI::Label
      UI::Label.new(text, @family, size)
    end
  end
end
