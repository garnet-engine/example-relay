require "garnet-engine"
require "garnet-ecs/gameplay"
require "garnet-audio/plugin"
require "garnet-physics-scene"

# Relay: keep a falling puck in play with a paddle. Box2D drives the bodies
# through `Physics::Scene::Plugin`; rules, scoring, the hit flash and sound
# are pure ECS world systems.
module Relay
  include Garnet::Prelude
  alias PS = Garnet::Physics::Scene

  STEP   = 1_f32 / 60
  SCALE  = 32_f32 # scene units per meter
  WIDTH  =    640
  HEIGHT =    400
  # Logical space above the field reserved for the HUD.
  HUD_HEIGHT = 102

  ORIGIN      = Vec2.new(10, 4)
  PADDLE_HOME = Vec2.new(10, 10.85)
  PADDLE_SIZE = Vec2.new(3.8, 0.45)
  PUCK_SIZE   = Vec2.new(0.58, 0.58)
  WHITE       = TextureRegion.new(Drawing.white)
  DEEP        = Color.new(0.023, 0.041, 0.072, 1)
  TEAL        = Color.new(0.17, 0.66, 0.65, 1)
  LIME        = Color.new(0.72, 0.94, 0.49, 1)
  GOLD        = Color.new(0.97, 0.69, 0.23, 1)

  # The player's paddle. *move* is this tick's horizontal speed in m/s.
  struct Paddle < Component
    getter move : Float32

    def initialize(@move = 0_f32)
    end
  end

  struct Puck < Component
  end

  # Brightness of the return flash, from 1 at a hit down to 0.
  struct Flash < Component
    getter value : Float32

    def initialize(@value = 0_f32)
    end
  end

  # Score of the current run.
  class Score
    property hits = 0
    property misses = 0
  end

  # Synthesized sound effects stored as a world resource.
  class SoundBank
    getter score_note : Audio::Sound
    getter miss_note : Audio::Sound

    def initialize
      @score_note = Game.note(523.25)
      @miss_note = Game.note(196.0)
    end
  end

  # Emitted when the puck bounces off the paddle.
  record Returned, hits : Int32
  # Emitted when the puck falls past the paddle.
  record Missed, misses : Int32
  # Emit to start a new run; the game emits `Restarted` once it has.
  record Restart
  record Restarted

  class Game
    include Plugin

    def build(world : World) : Nil
      world.add_plugin(PS::Plugin.new(units_per_meter: SCALE)) unless world.plugin?(PS::Plugin)
      world.require_plugin(Audio::Plugin)
      world.resource(Score) { Score.new }
      world.resource(SoundBank) { SoundBank.new }

      # Bodies are created by the physics plugin's observers, in spawn order.
      field = world.spawn(Name.new("field"))
      rectangle(world, field, 320, 200, WIDTH, HEIGHT, DEEP)
      rectangle(world, field, 320, 382, WIDTH, 2, TEAL)
      {0.25_f32, 19.75_f32}.each do |x|
        rail = Vec2.new(x, HEIGHT / (2_f32 * SCALE))
        world.spawn(sprite(16, HEIGHT, TEAL),
          PS::BodyDescription.new(:static, rail, [Garnet::Physics::BoxShape.new(0.5, HEIGHT / SCALE, restitution: 0.7)]),
          parent: field)
      end
      world.spawn(Name.new("paddle"), Paddle.new, Flash.new, sprite(PADDLE_SIZE.x * SCALE, PADDLE_SIZE.y * SCALE, TEAL),
        PS::BodyDescription.new(:kinematic, PADDLE_HOME, [Garnet::Physics::BoxShape.new(PADDLE_SIZE.x, PADDLE_SIZE.y)]),
        parent: field)
      world.spawn(Name.new("puck"), Puck.new, Transform.new, sprite(PUCK_SIZE.x * SCALE, PUCK_SIZE.y * SCALE, GOLD),
        PS::BodyDescription.new(:dynamic, ORIGIN, [Garnet::Physics::BoxShape.new(PUCK_SIZE.x, PUCK_SIZE.y, restitution: 0.55)]),
        parent: field)
      # Fit the field (plus a margin) below the HUD, top-aligned.
      world.spawn(Name.new("camera"), Camera2D.new(inset: {0, HUD_HEIGHT, 0, 0},
        fit: {-18, 0, WIDTH + 36, HEIGHT + 18}, align: {0.5, 0}))

      world.schedule.add(:fixed_update, -10, name: "relay.paddle") { |w, seconds| steer(w, seconds) }
      world.schedule.add(:fixed_update, 10, name: "relay.rules") { |w, _| rules(w) }
      world.schedule.add(:update, name: "relay.restart") { |w, _| restart(w) if w.events(Restart).any? }
      world.schedule.add(:update, name: "relay.flash") { |w, _| show_flash(w) }
      world.schedule.add(:update, name: "relay.quit") { |w, _| w.exit if w.resource(Actions).pressed?(:cancel) }
    end

    # Paddle position in meters.
    def self.paddle_x(world : World) : Float32
      paddle = first_entity(world, Paddle) || return PADDLE_HOME.x
      position(paddle).x
    end

    # Position in meters of a body entity, from the `Pose` the physics plugin writes.
    protected def self.position(entity : Entity) : Vec2
      matrix = entity[Scene::Components::Pose].matrix
      Vec2.new(matrix[0, 3], matrix[1, 3]) / SCALE
    end

    protected def self.first_entity(world : World, marker : T.class) : Entity? forall T
      found : Entity? = nil
      world.query(marker) do |entity, _|
        found = entity
        break
      end
      found
    end

    # Steers the kinematic paddle from the `:move` action.
    private def steer(world : World, seconds : Float32) : Nil
      paddle = Game.first_entity(world, Paddle) || return
      move = world.resource(Actions).vec2(:move).x * 10
      current = Game.position(paddle).x
      target = (current + move * seconds).clamp(2.5_f32, 17.5_f32)
      paddle.mut(Paddle).move = move
      paddle << PS::KinematicTarget.new(Vec2.new(target * SCALE, PADDLE_HOME.y * SCALE))
    end

    # Scores returns and misses after the physics step.
    private def rules(world : World) : Nil
      paddle = Game.first_entity(world, Paddle) || return
      puck = Game.first_entity(world, Puck) || return
      score = world.resource(Score)
      sounds = world.resource(SoundBank)

      world.events(PS::ContactBegan) do |contact|
        next unless contact.involves?(paddle) && contact.involves?(puck)
        score.hits += 1
        world.emit(Returned.new(score.hits))
        flash(world, paddle)
        play(world, paddle, sounds.score_note)
        puck_x = Game.position(puck).x
        speed = paddle[Paddle].move
        puck << PS::SetVelocity.new(Vec2.new((puck_x - Game.position(paddle).x) * 2 + speed * 0.2, -8) * SCALE)
      end
      if Game.position(puck).y > HEIGHT / SCALE + 0.4_f32
        score.misses += 1
        world.emit(Missed.new(score.misses))
        play(world, paddle, sounds.miss_note)
        reset_puck(puck)
      end
    end

    private def restart(world : World) : Nil
      paddle = Game.first_entity(world, Paddle) || return
      puck = Game.first_entity(world, Puck) || return
      score = world.resource(Score)
      score.hits = score.misses = 0
      world.tweens.cancel("relay.flash")
      paddle.mut(Flash).value = 0
      paddle << PS::Teleport.new(PADDLE_HOME * SCALE, angle: 0)
      paddle << PS::SetVelocity.new(Vec2.new(0, 0))
      reset_puck(puck)
      world.emit(Restarted.new)
    end

    private def reset_puck(puck : Entity) : Nil
      puck << PS::Teleport.new(ORIGIN * SCALE, angle: 0)
      puck << PS::SetVelocity.new(Vec2.new(0, 0))
    end

    # 1 → 0.72 in 100 ms, then → 0 by 450 ms.
    private def flash(world : World, paddle : Entity) : Nil
      world.tweens.cancel("relay.flash")
      world.tween_sequence(tag: "relay.flash") do |s|
        s.tween(paddle, Flash, from: {value: 1}, to: {value: 0.72}, over: 100.milliseconds)
        s.tween(paddle, Flash, to: {value: 0}, over: 350.milliseconds)
      end
    end

    private def show_flash(world : World) : Nil
      world.query(Flash, Mut(Sprite), changed: {Flash}) do |_, flash, sprite|
        sprite.tint = TEAL.lerp(LIME, flash.value)
        scale = 1_f32 + flash.value * 0.3_f32
        world.query(Mut(Transform), Puck) do |_, transform, _|
          transform.set(scale_x: scale, scale_y: scale)
        end
      end
    end

    private def play(world : World, paddle : Entity, note : Audio::Sound) : Nil
      pan = ((Game.position(paddle).x - 10_f32) / 10_f32).clamp(-1_f32, 1_f32)
      world.resource(Audio::Output).play(note, gain: 0.35_f32, pan: pan)
    end

    private def rectangle(world : World, parent : Entity, x, y, width, height, tint : Color) : Entity
      world.spawn(sprite(width, height, tint), Transform.new(x: x, y: y), parent: parent)
    end

    private def sprite(width, height, tint : Color) : Sprite
      Sprite.new(WHITE, width: width, height: height, anchor_x: 0.5, anchor_y: 0.5, tint: tint)
    end

    protected def self.note(frequency : Float64) : Audio::Sound
      frames = Audio::SAMPLE_RATE // 8
      samples = Slice(Float32).new(frames * 2) do |index|
        frame = index // 2
        attack = {frame / 96.0, 1.0}.min
        envelope = attack * (1.0 - frame / frames.to_f64)**2
        (0.22 * envelope * Math.sin(2 * Math::PI * frequency * frame / Audio::SAMPLE_RATE)).to_f32
      end
      Audio::Sound.new(samples)
    end
  end
end
