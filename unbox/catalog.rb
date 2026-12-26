# 箱子、物品和掉率都在这里改。改完重启服务器生效。
# 已经发给玩家的物品靠「箱子id + 序号」识别，所以不要调换已有物品的顺序。
module Catalog
  # odds：抽到这个稀有度的概率（%），加起来必须是 100
  # worth：物品基础价值 = 箱子价格 × worth
  # craft：合成下一级需要几件（nil 表示不能再合成）
  RARITIES = [
    { id: 'common', name: '普通', odds: 60.0, worth: 0.22, craft: 3 },
    { id: 'rare',   name: '稀有', odds: 25.0, worth: 0.64, craft: 3 },
    { id: 'epic',   name: '史诗', odds: 10.5, worth: 1.80, craft: 3 },
    { id: 'legend', name: '传说', odds: 3.9,  worth: 5.50, craft: 5 },
    { id: 'myth',   name: '神话', odds: 0.6,  worth: 27.0, craft: nil }
  ].freeze

  PITY        = 50    # 同一种箱子连开这么多次，最后一次必出传说或神话
  START_COINS = 1000  # 新玩家的金币
  CLAIM_COINS = 300   # 每次领取的补给
  CLAIM_EVERY = 300   # 领取间隔（秒）
  BAG_MAX     = 300   # 背包上限
  SHINY_ODDS  = 3.0   # 闪光概率（%）
  SHINY_MULT  = 3     # 闪光物品的价值倍数

  # 每件物品：[名字, 图形, 主色, 副色, 点缀色, 价值微调]
  # 顺序固定：3 普通、2 稀有、1 史诗、1 传说、1 神话
  LAYOUT = [0, 0, 0, 1, 1, 2, 3, 4].freeze

  CASES = [
    { id: 'dock', name: '码头木箱', price: 100, paint: '#a8743c', trim: '#5f3d1c', items: [
      ['缺口水手刀',   'dagger',  '#9aa5a3', '#6b4a2b', '#b98a4a', 0.9],
      ['受潮的灯笼',   'lantern', '#7c6a55', '#4a3d30', '#d8b56a', 1.0],
      ['船工铜钥匙',   'key',     '#b57a3c', '#7d4f22', '#e0b070', 1.1],
      ['停摆的航海表', 'watch',   '#c9a45c', '#f1e6cc', '#33505a', 0.9],
      ['蓝鲸油瓶',     'flask',   '#4f9bb8', '#cfe5ea', '#8a6238', 1.1],
      ['鲨齿弯刀',     'sword',   '#d5e2e6', '#2b6f86', '#f2efe4', 1.0],
      ['守夜人的灯',   'lantern', '#2f4d57', '#1b2f36', '#ffd34d', 1.0],
      ['沉船王冠',     'crown',   '#e3b23c', '#2f8f86', '#ff7a59', 1.0]
    ] },
    { id: 'forge', name: '铁匠铁箱', price: 300, paint: '#59636b', trim: '#2e353a', items: [
      ['学徒铁锤',   'hammer', '#7f8a91', '#7a5432', '#565f65', 0.9],
      ['卷刃短剑',   'sword',  '#aeb6b9', '#59442f', '#8a8f91', 1.0],
      ['炉灰圆盾',   'shield', '#6d6a66', '#8d8983', '#4b4946', 1.1],
      ['淬火战斧',   'axe',    '#8fa9bb', '#6a4427', '#d97b3a', 0.9],
      ['铆钉头盔',   'helm',   '#8c979e', '#566068', '#c99a4b', 1.1],
      ['熔心锤',     'hammer', '#d2572b', '#3a2a24', '#ffc04a', 1.0],
      ['龙鳞盾',     'shield', '#2f7d57', '#d6a63a', '#9fe0a8', 1.0],
      ['第一把剑',   'sword',  '#fff0c2', '#a3301f', '#ffcc3d', 1.0]
    ] },
    { id: 'tomb', name: '墓室石匣', price: 800, paint: '#b79f77', trim: '#6e5b3c', items: [
      ['陶土面具',     'mask',   '#b5714b', '#7e4a2f', '#e2b48f', 0.9],
      ['干涸药瓶',     'flask',  '#8c8a63', '#d8d3b4', '#6f5a3a', 1.0],
      ['守墓人钥匙',   'key',    '#6f7d74', '#465049', '#a9b8ad', 1.1],
      ['青铜匕首',     'dagger', '#5fa08a', '#8a5a2c', '#d9a552', 0.9],
      ['圣甲虫戒指',   'ring',   '#d1a03f', '#8b6420', '#2f8fb0', 1.1],
      ['黑曜石权杖',   'staff',  '#38304a', '#c79b3b', '#8e6fd8', 1.0],
      ['金箔面具',     'mask',   '#f0bd3f', '#1f5f8f', '#fff0b8', 1.0],
      ['不灭的眼睛',   'gem',    '#e0452f', '#7e1420', '#ffd98a', 1.0]
    ] },
    { id: 'star', name: '星舰货舱', price: 2000, paint: '#d9dcd6', trim: '#e2632b', items: [
      ['冷却液罐',   'flask',  '#6fd0c4', '#e4efec', '#62707a', 0.9],
      ['舱门密钥',   'key',    '#aab6bf', '#6a7781', '#f07a3c', 1.0],
      ['宇航头盔',   'helm',   '#e9ecea', '#9aa7ae', '#f0a23c', 1.1],
      ['磁轨弓',     'bow',    '#5b6f86', '#c6d3dd', '#4fd6ff', 0.9],
      ['离子短刃',   'dagger', '#7be3ff', '#38454f', '#e8fbff', 1.1],
      ['引力戒指',   'ring',   '#7a86c9', '#3a3f73', '#e9b3ff', 1.0],
      ['彗星法杖',   'staff',  '#dfe7f2', '#33508f', '#7ef0ff', 1.0],
      ['坍缩星核',   'gem',    '#4a2fb0', '#16103d', '#ff9df0', 1.0]
    ] },
    { id: 'royal', name: '王室宝匣', price: 5000, paint: '#8e2438', trim: '#d9a93f', items: [
      ['侍卫长剑',     'sword',  '#cfd6d8', '#8e2438', '#d9a93f', 0.9],
      ['宫廷怀表',     'watch',  '#d9a93f', '#fbf3de', '#8e2438', 1.0],
      ['猎场长弓',     'bow',    '#7c4c26', '#ead9b4', '#3f7d4a', 1.1],
      ['镶银战盔',     'helm',   '#dfe4e8', '#7e8b98', '#8e2438', 0.9],
      ['红宝石戒指',   'ring',   '#e8c25a', '#9b7424', '#d92546', 1.1],
      ['假面舞会面具', 'mask',   '#6a2f86', '#e3b84a', '#f3d9ff', 1.0],
      ['加冕之斧',     'axe',    '#f0cd63', '#5b1d2b', '#ffffff', 1.0],
      ['无主王冠',     'crown',  '#ffd23f', '#b0162f', '#6ff0ff', 1.0]
    ] }
  ].freeze

  CASE = CASES.map { |c| [c[:id], c] }.to_h.freeze

  ITEMS = CASES.flat_map { |c|
    c[:items].each_with_index.map { |(name, shape, a, b, hi, tweak), i|
      r = LAYOUT[i]
      share = LAYOUT.count(r)
      [format('%s-%d', c[:id], i), {
        id: format('%s-%d', c[:id], i), case: c[:id], name: name, shape: shape, colors: [a, b, hi],
        rarity: r, value: (c[:price] * RARITIES[r][:worth] * tweak).round,
        odds: (RARITIES[r][:odds] / share).round(3)
      }]
    }
  }.to_h.freeze

  raise '各稀有度的概率加起来必须是 100' unless (RARITIES.sum { |r| r[:odds] } - 100).abs < 1e-9
  CASES.each { |c| raise "#{c[:name]} 必须正好有 #{LAYOUT.size} 件物品" unless c[:items].size == LAYOUT.size }

  # 品相 q 是 0..1，价值在 0.7 到 1.3 倍之间
  def self.price(item)
    base = ITEMS.fetch(item['d'])[:value] * (0.7 + 0.6 * item['q'])
    [(base * (item['s'] ? SHINY_MULT : 1)).round, 1].max
  end

  def self.pool(case_id, rarity)
    ITEMS.values.select { |i| i[:case] == case_id && i[:rarity] == rarity }
  end

  def self.public_view
    {
      rarities: RARITIES, pity: PITY, claimCoins: CLAIM_COINS, claimEvery: CLAIM_EVERY, bagMax: BAG_MAX,
      shinyOdds: SHINY_ODDS, shinyMult: SHINY_MULT,
      cases: CASES.map { |c| { id: c[:id], name: c[:name], price: c[:price], paint: c[:paint], trim: c[:trim] } },
      items: ITEMS.values
    }
  end
end
