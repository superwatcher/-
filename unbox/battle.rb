require 'json'
require_relative 'catalog'

# 对战地图和装备数值，都在这里改。改完重启服务器生效。
module Battle
  TILE = 48
  RADIUS = 18
  ROUND = 180          # 一局多少秒
  REST = 10            # 局间休息
  FIGHTERS = 6         # 真人不够时用机器人补到这个人数
  HUMANS_MAX = 12      # 每张地图最多几个真人
  RESPAWN = 3.0
  HP = 100
  SPEED = 215.0
  DASH_SPEED = 850.0
  DASH_TIME = 0.16
  DASH_COOL = 2.6
  HEAL = 40            # 医疗包回血
  CRATE_COINS = 40     # 空投箱
  KILL_BOT = 8
  KILL_HUMAN = 25
  KILL_REPEAT = 5      # 一局里对同一个真人最多给几次击败奖金，防止互刷
  PRIZES = [150, 90, 50].freeze

  # 稀有度带来的强度倍数。差距故意不大，操作比装备重要。
  POWER = [1.0, 1.08, 1.16, 1.26, 1.38].freeze

  # dmg 伤害，cool 攻击间隔（秒），wind 出手前摇，reach 距离，arc 半角（弧度），push 击退
  WEAPONS = {
    'club'   => { dmg: 15, cool: 0.52, wind: 0.05, reach: 62, arc: 0.9,  push: 150 },
    'sword'  => { dmg: 22, cool: 0.55, wind: 0.06, reach: 76, arc: 0.95, push: 160 },
    'dagger' => { dmg: 13, cool: 0.29, wind: 0.03, reach: 58, arc: 0.7,  push: 60, speed: 1.08 },
    'axe'    => { dmg: 33, cool: 0.90, wind: 0.14, reach: 80, arc: 1.3,  push: 200 },
    'hammer' => { dmg: 38, cool: 1.05, wind: 0.20, reach: 74, arc: 0.9,  push: 460 },
    'bow'    => { dmg: 20, cool: 0.72, wind: 0.05, shot: 720.0, reach: 620, push: 90 },
    'staff'  => { dmg: 26, cool: 1.05, wind: 0.12, shot: 430.0, reach: 480, push: 220, blast: 74 }
  }.freeze

  SLOTS = { 'weapon' => %w[sword dagger axe hammer bow staff], 'armor' => %w[shield helm],
            'charm' => %w[ring gem crown mask lantern flask key watch] }.freeze
  SLOT = SLOTS.flat_map { |slot, shapes| shapes.map { |s| [s, slot] } }.to_h.freeze

  WEAPON_TEXT = {
    'sword' => '均衡近战', 'dagger' => '出手快，跑得快', 'axe' => '挥砍范围大', 'hammer' => '伤害高，能击退',
    'bow' => '远程，箭很快', 'staff' => '远程，命中会爆炸'
  }.freeze

  # 图例：# 高墙（挡人挡子弹） ~ 水或深坑（只挡人） = 流沙（减速） s 出生点 + 医疗包 o 空投点
  # 只画左半边，右半边自动镜像，两侧完全公平。
  MAPS = [
    { id: 'dock', name: '码头堆场', note: '集装箱多，视野开阔的水道适合弓和法杖', half: %w[
      ################
      #..............~
      #.s.........s..~
      #....####......~
      #....####.......
      #.............##
      #..##.........##
      #..##...~~......
      #..##...~~..###.
      #+......~~......
      #...........o...
      #.s...##.......o
      #.....##..###...
      #............+..
      #..###......~~..
      #...........~~..
      #......##...~~..
      #.s....##.....##
      #..........s..##
      #....###........
      #..............~
      ################
    ] },
    { id: 'tomb', name: '沉沙墓室', note: '流沙会拖慢脚步，石柱之间适合近身绕背', half: %w[
      ################
      #.s..........s..
      #..........##...
      #..##..##..##..=
      #..##..##.....==
      #.......+....===
      #............===
      ####..####..#.==
      #.....o.#...#...
      #.s.....#.......
      #....=..........
      #...===.....#..o
      #...===.#...#...
      #....=..#.......
      ####....####..==
      #............===
      #..##..##....===
      #..##..##..+..==
      #..............=
      #.s....####.....
      #............s..
      ################
    ] },
    { id: 'star', name: '失重货舱', note: '通道狭窄，中间是深坑，重锤能把人封在门口', half: %w[
      ################
      #.s.....#.......
      #.......#....s..
      #..~~...#..~~...
      #..~~......~~...
      #..........~~..#
      ######..####...#
      #......o.......#
      #.+.....~~......
      #...##..~~......
      #.s.##......##..
      #...##......##.o
      #.......~~......
      #.......~~...+..
      ####..####.....#
      #..............#
      #....#....~~...#
      #..~~#....~~....
      #..~~#..........
      #..........####.
      #.s.......s.....
      ################
    ] }
  ].map { |m| m.merge(rows: m[:half].map { |r| r + r.reverse }).reject { |k, _| k == :half } }.freeze

  def self.pct(n)
    "#{(n * 100).round}%"
  end

  # 把一套装备（物品种类 id）换算成战斗属性
  def self.stats(gear)
    st = { hp: HP, speed: 1.0, dmg: 1.0, rate: 1.0, block: 0.0, dash: 1.0, regen: 1.0, heal: 1.0, crate: 1.0, kind: 'club' }
    gear.each_value do |id|
      d = Catalog::ITEMS[id] or next
      p = POWER[d[:rarity]]
      case d[:shape]
      when 'shield'  then st[:block] = 0.28 * p
      when 'helm'    then st[:hp] += (22 * p).round
      when 'ring'    then st[:speed] += 0.07 * p
      when 'gem'     then st[:dmg] += 0.08 * p
      when 'crown'   then st[:hp] += (14 * p).round
      when 'mask'    then st[:dash] -= 0.25 * p
      when 'lantern' then st[:regen] += 1.0 * p
      when 'flask'   then st[:heal] += 0.4 * p
      when 'key'     then st[:crate] += 0.5 * p
      when 'watch'   then st[:rate] += 0.08 * p
      else
        st[:kind] = d[:shape]
        st[:dmg] += p - 1
        st[:speed] *= WEAPONS[d[:shape]][:speed] || 1
      end
    end
    st
  end

  def self.effect(d)
    p = POWER[d[:rarity]]
    case d[:shape]
    when 'shield'  then "正面伤害减少 #{pct(0.28 * p)}"
    when 'helm'    then "生命 +#{(22 * p).round}"
    when 'ring'    then "移动速度 +#{pct(0.07 * p)}"
    when 'gem'     then "伤害 +#{pct(0.08 * p)}"
    when 'crown'   then "生命 +#{(14 * p).round}"
    when 'mask'    then "冲刺冷却 -#{pct(0.25 * p)}"
    when 'lantern' then "脱战回血 +#{pct(1.0 * p)}"
    when 'flask'   then "医疗包效果 +#{pct(0.4 * p)}"
    when 'key'     then "空投金币 +#{pct(0.5 * p)}"
    when 'watch'   then "攻击速度 +#{pct(0.08 * p)}"
    else "伤害 #{(WEAPONS[d[:shape]][:dmg] * p).round}，#{WEAPON_TEXT[d[:shape]]}"
    end
  end

  def self.public_view
    { tile: TILE, radius: RADIUS, speed: SPEED, dashSpeed: DASH_SPEED, round: ROUND, fighters: FIGHTERS,
      prizes: PRIZES, killBot: KILL_BOT, killHuman: KILL_HUMAN, crate: CRATE_COINS, maps: MAPS,
      weapons: WEAPONS, gear: Catalog::ITEMS.map { |id, d| [id, { slot: SLOT[d[:shape]], text: effect(d) }] }.to_h }
  end

  Fighter = Struct.new(:id, :key, :name, :gear, :next_gear, :st, :out, :x, :y, :aim, :ix, :iy, :fire, :want_dash,
                       :hp, :dead_until, :safe_until, :cool, :hit_at, :dash_until, :dash_ready, :dx, :dy, :kx, :ky,
                       :hurt_at, :kills, :deaths, :earned, :paid, :brain, keyword_init: true) do
    def bot?
      key.nil?
    end

    def dead?
      !dead_until.nil?
    end
  end

  # 一张地图就是一个房间。没有真人时不运行。
  class Room
    attr_reader :map, :fighters

    def initialize(map, payout)
      @map = map
      @rows = map[:rows]
      @h = @rows.size
      @w = @rows[0].size
      @payout = payout
      @fighters = {}
      @seq = 0
      @spots = Hash.new { |h, k| h[k] = [] }
      @rows.each_with_index { |r, y| r.each_char.with_index { |c, x| @spots[c] << [(x + 0.5) * TILE, (y + 0.5) * TILE] } }
      reset(0.0)
    end

    def humans
      @fighters.values.reject(&:bot?)
    end

    def join(card, out, now)
      reset(now) if humans.empty?
      f = spawn_fighter(card[:key], card[:name], card[:gear], out)
      balance
      place(f, now)
      send_to(f, t: 'w', id: f.id, map: @map[:id])
      send_to(f, over_message(now)) if @over
      @dirty = true
      f
    end

    def leave(fighter)
      return unless @fighters[fighter.id].equal?(fighter)
      @fighters.delete(fighter.id)
      @shots.reject! { |s| s[:by].equal?(fighter) }
      balance
      @dirty = true
    end

    def input(f, msg)
      ix = num(msg['x'])
      iy = num(msg['y'])
      len = Math.hypot(ix, iy)
      len = 1.0 if len < 1
      f.ix = ix / len
      f.iy = iy / len
      f.aim = num(msg['a']) % (2 * Math::PI)
      f.fire = msg['f'] == 1
      f.want_dash = true if msg['d'] == 1
    end

    def tick(now, dt)
      return if humans.empty?
      @events = []
      if @over
        restart(now) if now >= @over
      else
        @fighters.each_value { |f| step(f, now, dt) }
        fly(now, dt)
        supplies(now)
        finish(now) if now >= @ends
      end
      broadcast(now)
    end

    # ---- 几何 ----
    def cell(x, y)
      cx = (x / TILE).floor
      cy = (y / TILE).floor
      return '#' if cx < 0 || cy < 0 || cx >= @w || cy >= @h
      @rows[cy][cx]
    end

    def blocked?(x, y)
      x0 = ((x - RADIUS) / TILE).floor
      x1 = ((x + RADIUS) / TILE).floor
      y0 = ((y - RADIUS) / TILE).floor
      y1 = ((y + RADIUS) / TILE).floor
      (y0..y1).any? do |cy|
        (x0..x1).any? do |cx|
          c = cx < 0 || cy < 0 || cx >= @w || cy >= @h ? '#' : @rows[cy][cx]
          next false unless c == '#' || c == '~'
          nx = x.clamp(cx * TILE, (cx + 1) * TILE)
          ny = y.clamp(cy * TILE, (cy + 1) * TILE)
          (x - nx)**2 + (y - ny)**2 < RADIUS * RADIUS
        end
      end
    end

    # 两点之间有没有遮挡。stops 是会挡住的格子。
    def clear?(x1, y1, x2, y2, stops = '#')
      n = (Math.hypot(x2 - x1, y2 - y1) / 12).ceil
      (1...n).none? { |i| stops.include?(cell(x1 + (x2 - x1) * i / n, y1 + (y2 - y1) * i / n)) }
    end

    private

    def num(v)
      v.is_a?(Numeric) && v.to_f.finite? ? v.to_f : 0.0
    end

    def reset(now)
      @fighters.delete_if { |_, f| f.bot? }
      @shots = []
      @over = nil
      @results = nil
      @ends = now + ROUND
      @packs = @spots['+'].map { |x, y| { x: x, y: y, at: now } }
      @crate = nil
      @crate_at = now + 12
      @dirty = true
    end

    def restart(now)
      reset(now)
      balance
      @fighters.each_value do |f|
        f.kills = f.deaths = f.earned = 0
        f.paid = Hash.new(0)
        place(f, now)
      end
    end

    def spawn_fighter(key, name, gear, out)
      id = (@seq += 1)
      @fighters[id] = Fighter.new(id: id, key: key, name: name, gear: gear, st: Battle.stats(gear), out: out, aim: 0.0,
                                  ix: 0.0, iy: 0.0, kills: 0, deaths: 0, earned: 0, paid: Hash.new(0), brain: {})
    end

    def balance
      want = humans.empty? ? 0 : [FIGHTERS - humans.size, 0].max
      bots = @fighters.values.select(&:bot?)
      bots.drop(want).each { |b| @fighters.delete(b.id) }
      return if humans.empty?
      (want - bots.size).times do
        no = (1..99).find { |n| @fighters.values.none? { |f| f.name == "装卸机#{n}号" } }
        place(spawn_fighter(nil, "装卸机#{no}号", bot_gear, nil), @clock || 0.0)
      end
    end

    def bot_gear
      SLOTS.map { |slot, shapes|
        next [slot, nil] if slot != 'weapon' && rand < 0.4
        [slot, Catalog::ITEMS.values.select { |d| shapes.include?(d[:shape]) && d[:rarity] <= 1 }.sample[:id]]
      }.to_h
    end

    def place(f, now)
      if f.next_gear
        f.gear = f.next_gear
        f.next_gear = nil
        f.st = Battle.stats(f.gear)
        @dirty = true
      end
      foes = @fighters.values.reject { |o| o.equal?(f) || o.dead? || o.x.nil? }
      spots = @spots['s'].sort_by { |x, y| -(foes.map { |o| Math.hypot(o.x - x, o.y - y) }.min || rand(999)) }
      f.x, f.y = spots.first(3).sample
      f.hp = f.st[:hp].to_f
      f.dead_until = nil
      f.safe_until = now + 2
      f.cool = f.dash_ready = f.hurt_at = 0.0
      f.hit_at = nil
      f.dash_until = 0.0
      f.kx = f.ky = 0.0
      f.want_dash = false
    end

    def step(f, now, dt)
      if f.dead?
        f.want_dash = false
        place(f, now) if now >= f.dead_until
        return
      end
      think(f, now) if f.bot?
      if f.want_dash
        f.want_dash = false
        if now >= f.dash_ready
          len = Math.hypot(f.ix, f.iy)
          f.dx, f.dy = len > 0.1 ? [f.ix / len, f.iy / len] : [Math.cos(f.aim), Math.sin(f.aim)]
          f.dash_until = now + DASH_TIME
          f.dash_ready = now + DASH_COOL * f.st[:dash]
          @events << ['d', f.id]
        end
      end
      if now < f.dash_until
        vx = f.dx * DASH_SPEED
        vy = f.dy * DASH_SPEED
      else
        v = SPEED * f.st[:speed] * (cell(f.x, f.y) == '=' ? 0.6 : 1)
        vx = f.ix * v
        vy = f.iy * v
      end
      move(f, (vx + f.kx) * dt, (vy + f.ky) * dt)
      fade = Math.exp(-9 * dt)
      f.kx *= fade
      f.ky *= fade
      f.hp = [f.hp + 4 * f.st[:regen] * dt, f.st[:hp]].min if now - f.hurt_at > 5
      arm = WEAPONS[f.st[:kind]]
      if f.fire && now >= f.cool && f.hit_at.nil?
        f.cool = now + arm[:cool] / f.st[:rate] * (f.bot? ? 1.3 : 1)
        f.hit_at = now + arm[:wind]
        f.safe_until = 0
        @events << ['a', f.id]
      end
      return unless f.hit_at && now >= f.hit_at
      f.hit_at = nil
      arm[:shot] ? shoot(f, arm) : swing(f, arm, now)
    end

    def move(f, dx, dy)
      n = [(Math.hypot(dx, dy) / 10).ceil, 1].max
      n.times do
        f.x += dx / n unless blocked?(f.x + dx / n, f.y)
        f.y += dy / n unless blocked?(f.x, f.y + dy / n)
      end
    end

    def damage(f, arm)
      arm[:dmg] * f.st[:dmg] * (f.bot? ? 0.65 : 1)
    end

    def swing(f, arm, now)
      @fighters.each_value do |v|
        next if v.equal?(f) || v.dead?
        dx = v.x - f.x
        dy = v.y - f.y
        dist = Math.hypot(dx, dy)
        next if dist > arm[:reach] + RADIUS
        next if dist > 34 && turn(Math.atan2(dy, dx), f.aim).abs > arm[:arc]
        next unless clear?(f.x, f.y, v.x, v.y)
        hurt(v, f, damage(f, arm), Math.atan2(dy, dx), arm[:push], now)
      end
    end

    def shoot(f, arm)
      @shots << { id: (@seq += 1), by: f, kind: f.st[:kind], x: f.x + Math.cos(f.aim) * 14, y: f.y + Math.sin(f.aim) * 14,
                  a: f.aim, left: arm[:reach].to_f, dmg: damage(f, arm) }
    end

    def fly(now, dt)
      @shots.reject! do |s|
        arm = WEAPONS[s[:kind]]
        go = arm[:shot] * dt
        n = (go / 12).ceil
        n.times.any? do
          s[:x] += Math.cos(s[:a]) * go / n
          s[:y] += Math.sin(s[:a]) * go / n
          s[:left] -= go / n
          hit = @fighters.values.find { |v| !v.equal?(s[:by]) && !v.dead? && Math.hypot(v.x - s[:x], v.y - s[:y]) < RADIUS + 7 }
          next false unless hit || s[:left] <= 0 || cell(s[:x], s[:y]) == '#'
          if arm[:blast]
            @events << ['b', s[:x].round, s[:y].round]
            @fighters.each_value do |v|
              next if v.equal?(s[:by]) || v.dead? || Math.hypot(v.x - s[:x], v.y - s[:y]) > arm[:blast]
              hurt(v, s[:by], s[:dmg] * (v.equal?(hit) ? 1 : 0.6), v.equal?(hit) ? s[:a] : Math.atan2(v.y - s[:y], v.x - s[:x]), arm[:push], now)
            end
          elsif hit
            hurt(hit, s[:by], s[:dmg], s[:a], arm[:push], now)
          end
          true
        end
      end
    end

    # 角度差，结果在 -π 到 π 之间
    def turn(a, b)
      (a - b + Math::PI) % (2 * Math::PI) - Math::PI
    end

    def hurt(v, by, dmg, angle, push, now)
      return if v.dead? || now < v.safe_until
      dmg *= 1 - v.st[:block] if turn(angle + Math::PI, v.aim).abs < 1.05
      v.hp -= dmg
      v.hurt_at = now
      v.kx += Math.cos(angle) * push * 2.2
      v.ky += Math.sin(angle) * push * 2.2
      @events << ['h', v.id, by.id, dmg.round, v.x.round, v.y.round]
      return if v.hp > 0
      v.hp = 0
      v.dead_until = now + RESPAWN
      v.hit_at = nil
      v.deaths += 1
      by.kills += 1
      @events << ['k', by.id, v.id]
      @dirty = true
      if v.bot?
        pay(by, KILL_BOT)
      elsif by.paid[v.key] < KILL_REPEAT
        by.paid[v.key] += 1
        pay(by, KILL_HUMAN)
      end
    end

    def pay(f, coins)
      return if f.bot?
      f.earned += coins
      @events << ['c', f.id, coins]
      @payout.call(f.key, coins)
    end

    def supplies(now)
      living = @fighters.values.reject(&:dead?)
      @packs.each do |p|
        next if now < p[:at]
        f = living.find { |o| o.hp < o.st[:hp] && Math.hypot(o.x - p[:x], o.y - p[:y]) < 34 } or next
        f.hp = [f.hp + HEAL * f.st[:heal], f.st[:hp]].min
        p[:at] = now + 15
        @events << ['p', f.id]
      end
      if @crate
        f = living.find { |o| Math.hypot(o.x - @crate[0], o.y - @crate[1]) < 36 } or return
        @crate = nil
        @crate_at = now + 20
        @events << ['o', f.id]
        pay(f, (CRATE_COINS * f.st[:crate]).round)
      elsif now >= @crate_at
        @crate = @spots['o'].sample
      end
    end

    def ranking
      @fighters.values.sort_by { |f| [-f.kills, f.deaths, f.id] }
    end

    def finish(now)
      @over = now + REST
      # 至少击败一次才有名次奖金，挂机拿不到
      ranking.first(PRIZES.size).each_with_index { |f, i| pay(f, PRIZES[i]) if f.kills > 0 }
      @results = ranking.map { |f| { id: f.id, name: f.name, bot: f.bot?, k: f.kills, d: f.deaths, coins: f.earned } }
      humans.each { |f| send_to(f, over_message(now)) }
    end

    def over_message(now)
      { t: 'e', next: (@over - now).round(1), list: @results }
    end

    def broadcast(now)
      @clock = now
      if @dirty
        list = ranking.map { |f|
          { id: f.id, name: f.name, bot: f.bot?, gear: f.gear, max: f.st[:hp], kind: f.st[:kind],
            speed: (SPEED * f.st[:speed]).round(2), k: f.kills, d: f.deaths }
        }
        text = JSON.generate(t: 'r', list: list)
        humans.each { |f| f.out.call(text) }
        @dirty = false
      end
      text = JSON.generate(
        t: 's', left: [@over ? 0 : @ends - now, 0].max.round(1),
        p: @fighters.values.map { |f|
          bits = (f.dead? ? 1 : 0) | (now < f.safe_until ? 2 : 0) | (now < f.dash_until ? 4 : 0)
          [f.id, f.x.round(1), f.y.round(1), f.aim.round(2), f.hp.ceil, bits, [f.dash_ready - now, 0].max.round(2),
           f.dead? ? [f.dead_until - now, 0].max.round(1) : 0]
        },
        b: @shots.map { |s| [s[:id], s[:x].round, s[:y].round, s[:a].round(2), s[:kind] == 'bow' ? 0 : 1] },
        k: @packs.map { |p| now >= p[:at] ? 1 : 0 }, c: @crate, e: @events
      )
      humans.each { |f| f.out.call(text) }
    end

    def send_to(f, msg)
      f.out&.call(JSON.generate(msg))
    end

    # ---- 机器人 ----
    def think(f, now)
      b = f.brain
      arm = WEAPONS[f.st[:kind]]
      foe = @fighters.values.reject { |o| o.equal?(f) || o.dead? }.min_by { |o| Math.hypot(o.x - f.x, o.y - f.y) }
      f.fire = false
      unless foe
        f.ix = f.iy = 0.0
        return
      end
      dist = Math.hypot(foe.x - f.x, foe.y - f.y)
      sight = clear?(f.x, f.y, foe.x, foe.y)
      if now >= b.fetch(:plan, 0)
        b[:plan] = now + 0.3 + rand * 0.2
        # 半天没挪窝，多半是贴着墙横移：换个方向，并直接按路线走
        b[:stuck] = b[:was] && Math.hypot(f.x - b[:was][0], f.y - b[:was][1]) < 8
        b[:was] = [f.x, f.y]
        b[:side] = b[:stuck] ? -b.fetch(:side, 1) : [-1, 1].sample if b[:stuck] || rand < 0.3
        b[:off] = (rand - 0.5) * (arm[:shot] ? 0.3 : 0.5)
        packs = f.hp < f.st[:hp] * 0.4 ? @packs.select { |p| now >= p[:at] } : []
        pack = packs.min_by { |p| Math.hypot(p[:x] - f.x, p[:y] - f.y) }
        goal = pack ? [pack[:x], pack[:y]] : [foe.x, foe.y]
        b[:flee] = !pack.nil?
        # 直线能走就直接过去；卡住时改走路线，因为身体可能被墙角挡着
        straight = !b[:stuck] && Math.hypot(goal[0] - f.x, goal[1] - f.y) < 200 && clear?(f.x, f.y, goal[0], goal[1], '#~')
        b[:to] = straight ? (pack ? goal : nil) : route(f.x, f.y, *goal)
        f.want_dash = true if (dist > 160 && dist < 330 && sight && !arm[:shot] && rand < 0.2) || (pack && rand < 0.2)
      end
      to = b[:to]
      # 走到这一格就等下一次规划，避免来回抖
      dx, dy = to ? [to[0] - f.x, to[1] - f.y] : [foe.x - f.x, foe.y - f.y]
      near = arm[:shot] ? 190 : arm[:reach] * 0.7
      if sight && !b[:flee] && !(b[:stuck] && dist > near)
        angle = Math.atan2(foe.y - f.y, foe.x - f.x)
        far = arm[:shot] ? 380 : arm[:reach]
        if dist < near
          dx, dy = arm[:shot] && !b[:stuck] ? [f.x - foe.x, f.y - foe.y] : [-Math.sin(angle) * b.fetch(:side, 1), Math.cos(angle) * b.fetch(:side, 1)]
        elsif dist < far
          dx = -Math.sin(angle) * b.fetch(:side, 1)
          dy = Math.cos(angle) * b.fetch(:side, 1)
        end
      end
      len = Math.hypot(dx, dy)
      f.ix, f.iy = len > 4 || !to ? [dx / [len, 0.01].max, dy / [len, 0.01].max] : [0.0, 0.0]
      f.aim = (sight ? Math.atan2(foe.y - f.y, foe.x - f.x) + b.fetch(:off, 0) : Math.atan2(f.iy, f.ix)) % (2 * Math::PI)
      f.fire = sight && dist < (arm[:shot] ? 460 : arm[:reach] + RADIUS * 0.7)
    end

    # 广度优先找路，返回下一格的中心
    def route(x, y, tx, ty)
      from = (y / TILE).floor * @w + (x / TILE).floor
      goal = (ty / TILE).floor * @w + (tx / TILE).floor
      return [tx, ty] if from == goal
      prev = { goal => goal }
      queue = [goal]
      i = 0
      while (c = queue[i])
        i += 1
        [c - 1, c + 1, c - @w, c + @w].each do |n|
          next if prev.key?(n) || '#~'.include?(@rows[n / @w][n % @w])
          prev[n] = c
          return [(c % @w + 0.5) * TILE, (c / @w + 0.5) * TILE] if n == from
          queue << n
        end
      end
      nil
    end
  end

  # 管理所有房间：一个线程算战斗，一个线程发金币
  class Arena
    class Full < StandardError; end

    def initialize(game)
      @lock = Mutex.new
      @money = Queue.new
      @rooms = MAPS.map { |m| [m[:id], Room.new(m, ->(key, coins) { @money << [key, coins] })] }.to_h
      @cashier = Thread.new do
        while (key, coins = @money.pop)
          begin
            game.reward(key, coins)
          rescue StandardError => e
            warn "发放金币失败：#{e.message}"
          end
        end
      end
      @loop = Thread.new { run }
    end

    def join(room_id, card, out)
      @lock.synchronize do
        room = @rooms[room_id] or raise ArgumentError, '没有这张地图'
        # 同一个存档只能有一个角色在场，新的顶掉旧的
        @rooms.each_value { |r| r.humans.select { |f| f.key == card[:key] }.each { |f| r.leave(f); f.out.call(nil) } }
        raise Full, '这张地图满员了，换一张吧' if room.humans.size >= HUMANS_MAX
        [room, room.join(card, out, clock)]
      end
    end

    def leave(room, fighter)
      @lock.synchronize { room.leave(fighter) }
    end

    def input(room, fighter, msg)
      @lock.synchronize { room.input(fighter, msg) }
    end

    def regear(fighter, gear)
      @lock.synchronize { fighter.next_gear = gear }
    end

    def counts
      @lock.synchronize { @rooms.map { |id, r| [id, r.humans.size] }.to_h }
    end

    # 关服前把还没入账的金币发完
    def stop
      @stopped = true
      @loop.join
      @money << nil
      @cashier.join
    end

    private

    def clock
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end

    def run
      last = clock
      until @stopped
        now = clock
        begin
          @lock.synchronize { @rooms.each_value { |r| r.tick(now, [now - last, 0.1].min) } }
        rescue StandardError => e
          warn "对战出错：#{e.class} #{e.message}\n  #{e.backtrace.first(4).join("\n  ")}"
        end
        last = now
        sleep [0.05 - (clock - now), 0.002].max
      end
    end
  end
end
