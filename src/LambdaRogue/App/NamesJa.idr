||| Japanese names for monsters and items.
|||
||| The Core names things in English (`monsterName`, `itemDisplayNameIn`)
||| and keeps those strings in messages, saves and replays.  The Japanese
||| display translates a name only when it reads it: a monster name, or an
||| item name made of an optional count, a known label or appearance and
||| the usual suffixes (`+1`, `+1,+0`, `(cursed)`, `(5 charges)`).  Any
||| other string is left as it is, so tokens such as trap names or colours
||| pass through to their own translations.
module LambdaRogue.App.NamesJa

import Data.List
import Data.Maybe
import Data.String
import LambdaRogue.Core.Item
import LambdaRogue.Core.Monster
import LambdaRogue.Core.Types

%default covering

monsterJa : MonsterKind -> String
monsterJa Aquator = "アクエイター"
monsterJa Bat = "コウモリ"
monsterJa Centaur = "ケンタウロス"
monsterJa Dragon = "ドラゴン"
monsterJa Emu = "エミュー"
monsterJa VenusFlytrap = "ハエトリソウ"
monsterJa Griffin = "グリフィン"
monsterJa Hobgoblin = "ホブゴブリン"
monsterJa IceMonster = "アイスモンスター"
monsterJa Jabberwock = "ジャバウォック"
monsterJa Kestrel = "チョウゲンボウ"
monsterJa Leprechaun = "レプラコーン"
monsterJa Medusa = "メデューサ"
monsterJa Nymph = "ニンフ"
monsterJa Orc = "オーク"
monsterJa Phantom = "ファントム"
monsterJa Quagga = "クアッガ"
monsterJa Rattlesnake = "ガラガラヘビ"
monsterJa Snake = "ヘビ"
monsterJa Troll = "トロール"
monsterJa BlackUnicorn = "黒いユニコーン"
monsterJa Vampire = "吸血鬼"
monsterJa Wraith = "レイス"
monsterJa Xeroc = "ゼロック"
monsterJa Yeti = "イエティ"
monsterJa Zombie = "ゾンビ"

||| The Japanese name of a monster, given its English name.
public export
monsterNameJa : String -> Maybe String
monsterNameJa name =
  map monsterJa (find (\k => monsterName k == name) allMonsterKinds)

potionJa : PotionKind -> String
potionJa PotionConfusion = "混乱の薬"
potionJa PotionHallucination = "幻覚の薬"
potionJa PotionPoison = "毒の薬"
potionJa PotionStrength = "筋力増強の薬"
potionJa PotionSeeInvisible = "透明視の薬"
potionJa PotionHealing = "回復の薬"
potionJa PotionDetectMonsters = "怪物感知の薬"
potionJa PotionMagicDetection = "魔法感知の薬"
potionJa PotionRaiseLevel = "レベルアップの薬"
potionJa PotionExtraHealing = "特級回復の薬"
potionJa PotionHasteSelf = "加速の薬"
potionJa PotionRestoreStrength = "筋力回復の薬"
potionJa PotionBlindness = "盲目の薬"
potionJa PotionLevitation = "浮遊の薬"

scrollJa : ScrollKind -> String
scrollJa ScrollConfuseMonster = "怪物混乱の巻物"
scrollJa ScrollMagicMapping = "魔法の地図の巻物"
scrollJa ScrollHoldMonster = "怪物停止の巻物"
scrollJa ScrollSleep = "睡眠の巻物"
scrollJa ScrollEnchantArmor = "鎧強化の巻物"
scrollJa ScrollIdentifyPotion = "薬識別の巻物"
scrollJa ScrollIdentifyScroll = "巻物識別の巻物"
scrollJa ScrollIdentifyWeapon = "武器識別の巻物"
scrollJa ScrollIdentifyArmor = "鎧識別の巻物"
scrollJa ScrollIdentifyRingOrWand = "指輪・杖識別の巻物"
scrollJa ScrollScareMonster = "怪物退散の巻物"
scrollJa ScrollFoodDetection = "食料感知の巻物"
scrollJa ScrollTeleportation = "テレポートの巻物"
scrollJa ScrollEnchantWeapon = "武器強化の巻物"
scrollJa ScrollCreateMonster = "怪物召喚の巻物"
scrollJa ScrollRemoveCurse = "解呪の巻物"
scrollJa ScrollAggravateMonsters = "怪物激怒の巻物"
scrollJa ScrollProtectArmor = "鎧保護の巻物"

wandJa : WandKind -> String
wandJa WandLight = "光の杖"
wandJa WandInvisibility = "透明化の杖"
wandJa WandLightning = "稲妻の杖"
wandJa WandFire = "炎の杖"
wandJa WandCold = "冷気の杖"
wandJa WandPolymorph = "変身の杖"
wandJa WandMagicMissile = "魔法の矢の杖"
wandJa WandHasteMonster = "怪物加速の杖"
wandJa WandSlowMonster = "怪物減速の杖"
wandJa WandDrainLife = "生命吸収の杖"
wandJa WandNothing = "無の杖"
wandJa WandTeleportAway = "追放の杖"
wandJa WandTeleportTo = "引き寄せの杖"
wandJa WandCancellation = "無効化の杖"

ringJa : RingKind -> String
ringJa RingProtection = "守りの指輪"
ringJa RingAddStrength = "筋力の指輪"
ringJa RingSustainStrength = "筋力維持の指輪"
ringJa RingSearching = "探索の指輪"
ringJa RingSeeInvisible = "透明視の指輪"
ringJa RingAdornment = "装飾の指輪"
ringJa RingAggravateMonster = "怪物激怒の指輪"
ringJa RingDexterity = "器用さの指輪"
ringJa RingIncreaseDamage = "攻撃力の指輪"
ringJa RingRegeneration = "再生の指輪"
ringJa RingSlowDigestion = "消化遅延の指輪"
ringJa RingTeleportation = "テレポートの指輪"
ringJa RingStealth = "忍び足の指輪"
ringJa RingMaintainArmor = "鎧維持の指輪"

weaponJa : WeaponKind -> String
weaponJa Mace = "メイス"
weaponJa LongSword = "ロングソード"
weaponJa ShortBow = "ショートボウ"
weaponJa Arrow = "矢"
weaponJa Dagger = "短剣"
weaponJa TwoHandedSword = "両手剣"
weaponJa Dart = "ダーツ"
weaponJa Shuriken = "手裏剣"
weaponJa Spear = "槍"

armorJa : ArmorKind -> String
armorJa LeatherArmor = "革鎧"
armorJa RingMail = "リングメイル"
armorJa StuddedLeather = "鋲付き革鎧"
armorJa ScaleMail = "スケイルメイル"
armorJa ChainMail = "チェインメイル"
armorJa SplintMail = "スプリントメイル"
armorJa BandedMail = "バンデッドメイル"
armorJa PlateMail = "プレートメイル"

||| The counter word for a stack: arrows and darts are 本, shuriken 枚.
counterJa : String -> String
counterJa "shuriken" = "枚"
counterJa _ = "本"

potionColorJa : List (String, String)
potionColorJa =
  [ ("blue", "青い"), ("red", "赤い"), ("green", "緑の"), ("yellow", "黄色い")
  , ("black", "黒い"), ("purple", "紫の"), ("white", "白い")
  , ("orange", "橙色の"), ("pink", "桃色の"), ("cyan", "水色の")
  , ("silver", "銀色の"), ("golden", "金色の"), ("brown", "茶色の")
  , ("clear", "透明な") ]

materialJa : List (String, String)
materialJa =
  [ ("oak", "樫"), ("crystal", "水晶"), ("silver", "銀"), ("golden", "金")
  , ("gold", "金"), ("ebony", "黒檀"), ("ivory", "象牙"), ("copper", "銅")
  , ("iron", "鉄"), ("maple", "楓"), ("willow", "柳"), ("jade", "翡翠")
  , ("obsidian", "黒曜石"), ("pearl", "真珠"), ("runed", "ルーン文字")
  , ("ruby", "ルビー"), ("sapphire", "サファイア"), ("emerald", "エメラルド")
  , ("topaz", "トパーズ"), ("wooden", "木"), ("opal", "オパール") ]

||| `"blue potion"` is `"青い薬"`; an unknown word keeps the English.
appearanceJa : String -> Maybe String
appearanceJa s =
  case words s of
    ["scroll", "labeled"] => Nothing
    ("scroll" :: "labeled" :: title) => Just ("「" ++ unwords title ++ "」と書かれた巻物")
    [w, "potion"] => map (++ "薬") (lookup w potionColorJa)
    [w, "wand"] => map (++ "の杖") (lookup w materialJa)
    [w, "ring"] => map (++ "の指輪") (lookup w materialJa)
    _ => Nothing

||| English label to Japanese label, longest first so that "ring mail"
||| wins over a shorter label it starts with.
labelTable : List (String, String)
labelTable =
  sortBy (\a, b => compare (length (fst b)) (length (fst a))) $
       map (\k => (potionName k, potionJa k)) allPotions
    ++ map (\k => (scrollName k, scrollJa k)) allScrolls
    ++ map (\k => (wandName k, wandJa k)) allWands
    ++ map (\k => (ringName k, ringJa k)) allRings
    ++ map (\k => (weaponName k, weaponJa k)) allWeapons
    ++ map (\k => (armorName k, armorJa k)) allArmors
    ++ [ ("some food", "食料"), ("slime-mold", "スライムモールド")
       , ("Amulet of Yendor", "イェンダーの魔除け"), ("gold", "金貨") ]
    ++ mapMaybe (\a => map (\j => (a, j)) (appearanceJa a))
         (potionAppearanceNames ++ scrollAppearanceNames
          ++ wandAppearanceNames ++ ringAppearanceNames)

digitsOnly : List Char -> Bool
digitsOnly [] = False
digitsOnly cs = all isDigit cs

signed : List Char -> Bool
signed ('+' :: ds) = digitsOnly ds
signed ('-' :: ds) = digitsOnly ds
signed _ = False

||| The suffix after a label: enchantment, curse and charges, each
||| optional and in that order.  `Nothing` when it is anything else.
suffixJa : String -> Maybe String
suffixJa s = go (words s)
  where
    tail' : List String -> Maybe String
    tail' [] = Just ""
    tail' ["(cursed)"] = Just " (呪い)"
    tail' ["(cursed)", n, "charges)"] = Nothing
    tail' [n, "charges)"] =
      case unpack n of
        ('(' :: ds) => if digitsOnly ds
                          then Just (" (残り" ++ pack ds ++ "回)") else Nothing
        _ => Nothing
    tail' _ = Nothing

    go : List String -> Maybe String
    go (e :: rest) =
      let cs = unpack e
      in if signed cs || (case break (== ',') cs of
                            (a, ',' :: b) => signed a && signed b
                            _ => False)
            then map (\t => " " ++ e ++ t) (tail' rest)
            else tail' (e :: rest)
    go [] = Just ""

||| Translate a label followed by a suffix, trying the longest labels
||| first.  `plural` matches the English plural "arrows".
labelled : Bool -> String -> Maybe (String, String, String)
labelled plural s = go labelTable
  where
    go : List (String, String) -> Maybe (String, String, String)
    go [] = Nothing
    go ((en, ja) :: rest) =
      let en' = if plural then en ++ "s" else en
      in if isPrefixOf en' s
            then case suffixJa (substr (length en') (length s) s) of
                   Just suf => Just (en, ja, suf)
                   Nothing => go rest
            else go rest

||| The Japanese name of an item, given the English display name.
public export
itemNameJa : String -> Maybe String
itemNameJa s =
  case break (== ' ') (unpack s) of
    (ds, ' ' :: rest) =>
      if digitsOnly ds
         then case labelled True (pack rest) of
                Just (en, ja, suf) =>
                  Just (pack ds ++ counterJa en ++ "の" ++ ja ++ suf)
                Nothing => single
         else single
    _ => single
  where
    single : Maybe String
    single = map (\(_, ja, suf) => ja ++ suf) (labelled False s)

||| A name in Japanese, or the string itself.  A tagged argument such as
||| `"monster:snake"` keeps its tag and translates the name after it.
public export
nameJa : String -> String
nameJa s =
  case monsterNameJa s of
    Just j => j
    Nothing =>
      case itemNameJa s of
        Just j => j
        Nothing =>
          case break (== ':') (unpack s) of
            (tag, ':' :: rest) =>
              case monsterNameJa (pack rest) of
                Just j => pack tag ++ ":" ++ j
                Nothing => s
            _ => s

||| Split on every occurrence of a separator.
splitOn : String -> String -> List String
splitOn sep s = map pack (go [] (unpack s))
  where
    sepL : List Char
    sepL = unpack sep

    go : List Char -> List Char -> List (List Char)
    go acc [] = [reverse acc]
    go acc cs@(c :: rest) =
      if isPrefixOf sepL cs && not (null sepL)
         then reverse acc :: go [] (drop (length sepL) cs)
         else go (c :: acc) rest

featureJa : String -> String
featureJa "you" = "あなた"
featureJa "trap" = "罠"
featureJa "unknown" = "不明"
featureJa "wall" = "壁"
featureJa "floor" = "床"
featureJa "corridor" = "通路"
featureJa "open door" = "開いた扉"
featureJa "closed door" = "閉じた扉"
featureJa "locked door" = "鍵のかかった扉"
featureJa "stairs up" = "上り階段"
featureJa "stairs down" = "下り階段"
featureJa other = nameJa other

||| The hover line `"(x, y)  tile  a / b"` in Japanese: the tile and every
||| feature are translated, the coordinates kept.
public export
hoverJa : String -> String
hoverJa s =
  case splitOn "  " s of
    (pos :: rest) =>
      joinBy "  " (pos :: map (\part => joinBy " / " (map featureJa (splitOn " / " part))) rest)
    [] => s
