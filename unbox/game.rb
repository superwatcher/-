require 'json'
require 'securerandom'
require 'digest'
require 'fileutils'
require_relative 'catalog'
require_relative 'battle'

# 游戏规则和存档。所有抽奖都在这里发生，网页只负责播放结果。
class Game
  class Oops < StandardError
    attr_reader :status
    def initialize(msg, status = 400)
      super(msg)
      @status = status
    end
  end

  REVEAL_DELAY = 7   # 抽到的东西晚几秒才进动态，免得动画没停就剧透
  MAX_PLAYERS  = 500

  def initialize(file)
    @file = file
    @lock = Mutex.new
    @seen = {}
    # 存档损坏时直接报错退出，不会用空存档盖掉它
    @db = File.exist?(file) ? JSON.parse(File.read(file, encoding: 'UTF-8')) : { 'players' => {}, 'feed' => [] }
  end

  def register(name)
    name = clean_name(name)
    sync do
      raise Oops, '玩家已满' if @db['players'].size >= MAX_PLAYERS
      raise Oops.new('这个名字有人用了，换一个', 409) if @db['players'].values.any? { |p| p['name'].casecmp?(name) }
      token = SecureRandom.hex(16)
      @db['players'][digest(token)] = {
        'name' => name, 'coins' => Catalog::START_COINS, 'items' => [], 'found' => {}, 'pity' => {},
        'opened' => 0, 'claimed' => 0, 'next' => 1
      }
      save
      { token: token, me: view(@db['players'][digest(token)]) }
    end
  end

  def me(token)
    as(token) { |p| { me: view(p) } }
  end

  def open(token, case_id, count)
    box = Catalog::CASE[case_id] or raise Oops, '没有这种箱子'
    raise Oops, '一次只能开 1 个或 5 个' unless [1, 5].include?(count)
    as(token) do |p|
      cost = box[:price] * count
      raise Oops, '金币不够' if p['coins'] < cost
      raise Oops, "背包放不下了，最多 #{Catalog::BAG_MAX} 件" if p['items'].size + count > Catalog::BAG_MAX
      p['coins'] -= cost
      p['opened'] += count
      won = Array.new(count) { give(p, *roll(p, case_id)) }
      won.each { |i| post(p, i, '开出') }
      save
      { won: won.map { |i| show(i) }, me: view(p) }
    end
  end

  def sell(token, ids)
    as(token) do |p|
      items = pick(p, ids)
      gain = items.sum { |i| Catalog.price(i) }
      p['items'] -= items
      p['coins'] += gain
      save
      { gain: gain, me: view(p) }
    end
  end

  # 几件同稀有度的物品换一件高一级的。从哪个箱子出，随机取自其中一件材料；品相取平均。
  def craft(token, ids)
    as(token) do |p|
      items = pick(p, ids)
      ranks = items.map { |i| Catalog::ITEMS[i['d']][:rarity] }.uniq
      raise Oops, '材料必须是同一个稀有度' unless ranks.size == 1
      need = Catalog::RARITIES[ranks[0]][:craft] or raise Oops, '神话已经是最高级了'
      raise Oops, "需要正好 #{need} 件" unless items.size == need
      from = Catalog::ITEMS[items[SecureRandom.random_number(need)]['d']][:case]
      pool = Catalog.pool(from, ranks[0] + 1)
      q = items.sum { |i| i['q'] } / need
      p['items'] -= items
      won = give(p, pool[SecureRandom.random_number(pool.size)][:id], q, false)
      post(p, won, '合成')
      save
      { won: [show(won)], me: view(p) }
    end
  end

  def keep(token, id, on)
    as(token) do |p|
      item = p['items'].find { |i| i['id'] == id } or raise Oops, '背包里没有这件物品'
      item['l'] = on ? true : false
      save
      { me: view(p) }
    end
  end

  # 装备或卸下。id 为 nil 表示卸下。
  def equip(token, slot, id)
    raise Oops, '没有这个装备栏' unless Battle::SLOTS.key?(slot)
    as(token) do |p|
      if id.nil?
        gear(p).delete(slot)
      else
        item = p['items'].find { |i| i['id'] == id } or raise Oops, '背包里没有这件物品'
        raise Oops, '这件物品放不进这个装备栏' unless Battle::SLOT[Catalog::ITEMS[item['d']][:shape]] == slot
        gear(p)[slot] = id
      end
      save
      { me: view(p) }
    end
  end

  # 上场用的资料：谁、叫什么、穿了什么
  def fighter(token)
    as(token) do |p|
      worn = gear(p).map { |slot, id| [slot, p['items'].find { |i| i['id'] == id }&.fetch('d')] }.to_h
      { key: digest(token.to_s), name: p['name'], gear: worn }
    end
  end

  # 对战赚到的金币，只由服务器内部调用
  def reward(key, coins)
    sync do
      player = @db['players'][key] or return
      player['coins'] += coins
      save
    end
  end

  def claim(token)
    as(token) do |p|
      wait = p['claimed'] + Catalog::CLAIM_EVERY - Time.now.to_i
      raise Oops, "补给还没到，再等 #{wait} 秒" if wait > 0
      p['claimed'] = Time.now.to_i
      p['coins'] += Catalog::CLAIM_COINS
      save
      { me: view(p) }
    end
  end

  def world(token)
    sync do
      now = Time.now.to_f
      key = digest(token.to_s)
      @seen[key] = now if @db['players'].key?(key)
      @seen.delete_if { |_, t| now - t > 20 }
      ranks = @db['players'].values
                            .map { |p| { name: p['name'], worth: worth(p), found: p['found'].size } }
                            .sort_by { |r| -r[:worth] }.first(10)
      { feed: @db['feed'].select { |f| f['at'] <= now }.last(24).reverse, ranks: ranks, online: @seen.size }
    end
  end

  # 抽一次，返回 [物品id, 品相, 是否闪光]
  def roll(player, case_id)
    streak = player['pity'][case_id].to_i + 1
    pool = Catalog::RARITIES.each_with_index.to_a
    pool = pool.last(2) if streak >= Catalog::PITY
    left = SecureRandom.random_number * pool.sum { |r, _| r[:odds] }
    rank = pool.find { |r, _| (left -= r[:odds]) < 0 }
    rank = (rank || pool.first)[1]
    player['pity'][case_id] = rank >= 3 ? 0 : streak
    items = Catalog.pool(case_id, rank)
    [items[SecureRandom.random_number(items.size)][:id], SecureRandom.random_number,
     SecureRandom.random_number * 100 < Catalog::SHINY_ODDS]
  end

  private

  def sync(&block)
    @lock.synchronize(&block)
  end

  def as(token)
    sync do
      player = @db['players'][digest(token.to_s)] or raise Oops.new('请先登记名字', 401)
      yield player
    end
  end

  # 旧存档没有装备栏，用到时补上
  def gear(player)
    player['gear'] ||= {}
  end

  def digest(token)
    Digest::SHA256.hexdigest(token)
  end

  def clean_name(name)
    raise Oops, '请填写名字' unless name.is_a?(String) && name.valid_encoding?
    name = name.gsub(/[[:cntrl:]\u200b-\u200f\u202a-\u202e\u2060-\u2069\ufeff]/, '').strip.gsub(/\s+/, ' ')
    raise Oops, '名字要 1 到 12 个字' unless (1..12).cover?(name.length)
    name
  end

  def give(player, def_id, quality, shiny)
    item = { 'id' => player['next'], 'd' => def_id, 'q' => quality.round(4), 's' => shiny, 'l' => false }
    player['next'] += 1
    player['items'] << item
    player['found'][def_id] = player['found'][def_id].to_i + 1
    item
  end

  # 找出要消耗的物品。任何一件不存在或已锁定，整个操作取消。
  def pick(player, ids)
    unless ids.is_a?(Array) && !ids.empty? && ids.size <= Catalog::BAG_MAX && ids.uniq.size == ids.size
      raise Oops, '没有选中物品'
    end
    mine = player['items'].map { |i| [i['id'], i] }.to_h
    items = ids.map { |id| mine[id] or raise Oops, '背包里没有这件物品' }
    raise Oops, '选中的物品里有锁定的' if items.any? { |i| i['l'] }
    raise Oops, '选中的物品里有正在装备的，先卸下' unless (ids & gear(player).values).empty?
    items
  end

  def post(player, item, verb)
    d = Catalog::ITEMS[item['d']]
    return if d[:rarity].zero? && !item['s']
    @db['feed'] << { 'who' => player['name'], 'verb' => verb, 'd' => item['d'], 's' => item['s'],
                     'at' => Time.now.to_f + (verb == '合成' ? 0 : REVEAL_DELAY) }
    @db['feed'] = @db['feed'].last(60)
  end

  def worth(player)
    player['coins'] + player['items'].sum { |i| Catalog.price(i) }
  end

  def show(item)
    item.merge('v' => Catalog.price(item))
  end

  def view(player)
    { name: player['name'], coins: player['coins'], items: player['items'].map { |i| show(i) },
      gear: gear(player), found: player['found'], pity: player['pity'], opened: player['opened'],
      claimIn: [player['claimed'] + Catalog::CLAIM_EVERY - Time.now.to_i, 0].max }
  end

  # 先写临时文件再改名，中途断电也不会留下半个存档
  def save
    FileUtils.mkdir_p(File.dirname(@file), mode: 0o700)
    tmp = "#{@file}.tmp"
    File.open(tmp, 'w', 0o600) do |f|
      f.write(JSON.generate(@db))
      f.fsync
    end
    File.rename(tmp, @file)
  end
end
