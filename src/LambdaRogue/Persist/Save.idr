||| `lambda-rogue.save.v1` snapshots for manual saves and crash recovery.
|||
||| The save is a complete `Game` snapshot: seed, RNG state, turn, depth,
||| player, every visited level, every item, knowledge and the current log.
||| Decoding validates the whole file before returning a `Game`; a damaged
||| save is rejected rather than partially applied.
|||
||| Writes use a temporary file in the same directory, `fsync`, a `.bak`
||| rename for the previous file and a final rename.  A crash therefore
||| leaves either the old save or the new save, never half of both.
module LambdaRogue.Persist.Save

import Data.Bits
import Data.List
import Data.Maybe
import Data.String
import Data.String.RC2
import Data.Vect
import Language.JSON
import LambdaRogue.Core.Bitset
import LambdaRogue.Core.Combat
import LambdaRogue.Core.Dungeon
import LambdaRogue.Core.Fov
import LambdaRogue.Core.Game
import LambdaRogue.Core.Geometry
import LambdaRogue.Core.Item
import LambdaRogue.Core.Monster
import LambdaRogue.Core.Rng
import LambdaRogue.Core.Survival
import LambdaRogue.Core.Types
import LambdaRogue.Persist.Codec
import LambdaRogue.Persist.Json
import LambdaRogue.Persist.Paths
import LambdaRogue.Version
import System.File.ReadWrite as File
import System.Posix.Errno
import System.Posix.File as Posix
import System.Posix.FileDesc as FD
import System.Posix.Process as Process
import System.Posix.Stdio as Stdio
import System.Posix.Time as Time
import Text.NumberFormat

%default covering

public export
saveFileSchema : String
saveFileSchema = "lambda-rogue.save.v1"

public export
data SaveKind = Manual | Autosave

public export
Eq SaveKind where
  Manual == Manual = True
  Autosave == Autosave = True
  _ == _ = False

public export
Show SaveKind where
  show Manual = "manual"
  show Autosave = "autosave"

public export
saveKindFromText : String -> Maybe SaveKind
saveKindFromText "manual" = Just Manual
saveKindFromText "autosave" = Just Autosave
saveKindFromText _ = Nothing

public export
record SaveFile where
  constructor MkSaveFile
  kind : SaveKind
  savedAt : String
  game : Game

-- Small JSON helpers -------------------------------------------------------

maybeIdToJSON : Maybe Bits32 -> JSON
maybeIdToJSON Nothing = JNull
maybeIdToJSON (Just i) = jsonBits32 i

maybeIdFromJSON : JSON -> Maybe (Maybe Bits32)
maybeIdFromJSON JNull = Just Nothing
maybeIdFromJSON j = Just <$> asBits32 j

maybeCoordToJSON : Maybe Coord -> JSON
maybeCoordToJSON Nothing = JNull
maybeCoordToJSON (Just c) = coordToJSON c

maybeCoordFromJSON : JSON -> Maybe (Maybe Coord)
maybeCoordFromJSON JNull = Just Nothing
maybeCoordFromJSON j = Just <$> coordFromJSON j

-- Items --------------------------------------------------------------------

locationToJSON : ItemLocation -> JSON
locationToJSON (OnFloor d p) =
  JObject [ ("kind", JString "floor")
          , ("depth", jsonInt d)
          , ("x", jsonInt p.x)
          , ("y", jsonInt p.y)
          ]
locationToJSON InPack = JObject [("kind", JString "pack")]
locationToJSON (CarriedBy m) =
  JObject [("kind", JString "monster"), ("monster", jsonBits32 m)]

locationFromJSON : JSON -> Maybe ItemLocation
locationFromJSON j = do
  kind <- field "kind" j >>= asString
  case kind of
    "floor" => do
      d <- field "depth" j >>= asInt32
      p <- coordFromJSON j
      pure (OnFloor d p)
    "pack" => Just InPack
    "monster" => CarriedBy <$> (field "monster" j >>= asBits32)
    _ => Nothing

public export
itemToJSON : Item -> JSON
itemToJSON i =
  JObject
    [ ("id", jsonBits32 i.id)
    , ("kind", JString (itemKindText i.kind))
    , ("location", locationToJSON i.location)
    , ("count", jsonInt i.count)
    , ("enchant", jsonInt i.enchant)
    , ("cursed", JBoolean i.cursed)
    , ("charges", jsonInt i.charges)
    , ("protected", JBoolean i.protected)
    , ("hitBonus", jsonInt i.hitBonus)
    ]

public export
itemFromJSON : JSON -> Maybe Item
itemFromJSON j = do
  iid <- field "id" j >>= asBits32
  kind <- field "kind" j >>= asString >>= itemKindFromText
  loc <- field "location" j >>= locationFromJSON
  count <- field "count" j >>= asInt32
  enchant <- field "enchant" j >>= asInt32
  cursed <- field "cursed" j >>= asBool
  charges <- field "charges" j >>= asInt32
  protected <- field "protected" j >>= asBool
  hitBonus <- case field "hitBonus" j of
                Nothing => pure (case kind of
                                   Weapon _ => enchant
                                   _ => the Int32 0)
                Just v => asInt32 v
  pure (MkItem iid kind loc count enchant cursed charges protected hitBonus)

-- Monsters, traps, rooms and levels ---------------------------------------

monsterToJSON : Monster -> JSON
monsterToJSON m =
  JObject
    [ ("id", jsonBits32 m.id)
    , ("kind", JString (monsterKindText m.kind))
    , ("pos", coordToJSON m.pos)
    , ("hp", jsonInt m.hp)
    , ("maxHp", jsonInt m.maxHp)
    , ("state", JString (monsterStateText m.state))
    , ("statuses", statusesToJSON m.statuses)
    ]

monsterFromJSON : JSON -> Maybe Monster
monsterFromJSON j = do
  mid <- field "id" j >>= asBits32
  kind <- field "kind" j >>= asString >>= monsterKindFromText
  pos <- field "pos" j >>= coordFromJSON
  hp <- field "hp" j >>= asInt32
  maxHp <- field "maxHp" j >>= asInt32
  state <- field "state" j >>= asString >>= monsterStateFromText
  statuses <- field "statuses" j >>= statusesFromJSON
  pure (MkMonster mid kind pos hp maxHp state statuses)

trapToJSON : Trap -> JSON
trapToJSON t =
  JObject
    [ ("pos", coordToJSON t.pos)
    , ("kind", JString (trapKindText t.kind))
    , ("revealed", JBoolean t.revealed)
    ]

trapFromJSON : JSON -> Maybe Trap
trapFromJSON j = do
  pos <- field "pos" j >>= coordFromJSON
  kind <- field "kind" j >>= asString >>= trapKindFromText
  revealed <- field "revealed" j >>= asBool
  pure (MkTrap pos kind revealed)

roomToJSON : Room -> JSON
roomToJSON r =
  JObject
    [ ("x", jsonInt r.x), ("y", jsonInt r.y)
    , ("w", jsonInt r.w), ("h", jsonInt r.h)
    , ("dark", JBoolean r.dark)
    ]

roomFromJSON : JSON -> Maybe Room
roomFromJSON j = do
  x <- field "x" j >>= asInt32
  y <- field "y" j >>= asInt32
  w <- field "w" j >>= asInt32
  h <- field "h" j >>= asInt32
  dark <- field "dark" j >>= asBool
  pure (MkRoom x y w h dark)

rowText : Vect 80 Tile -> String
rowText = pack . map tileText . toList

rowFromText : String -> Maybe (Vect 80 Tile)
rowFromText s = traverse tileFromText (unpack s) >>= toVect 80

gridToJSON : Grid -> JSON
gridToJSON g = JArray (map (JString . rowText) (toList g))

gridFromJSON : JSON -> Maybe Grid
gridFromJSON j = do
  rows <- asArray j >>= traverse asString
  vect <- traverse rowFromText rows
  toVect 22 vect

bitsetHex : Bitset -> String
bitsetHex = concatMap toHex . toList

levelToJSON : Level -> JSON
levelToJSON l =
  JObject
    [ ("depth", jsonInt l.depth)
    , ("tiles", gridToJSON l.tiles)
    , ("explored", JString (bitsetHex l.explored))
    , ("rooms", JArray (map roomToJSON l.rooms))
    , ("monsters", JArray (map monsterToJSON l.monsters))
    , ("traps", JArray (map trapToJSON l.traps))
    , ("upStairs", maybeCoordToJSON l.upStairs)
    , ("downStairs", maybeCoordToJSON l.downStairs)
    ]

levelFromJSON : JSON -> Maybe Level
levelFromJSON j = do
  d <- field "depth" j >>= asInt32
  tiles <- field "tiles" j >>= gridFromJSON
  explored <- field "explored" j >>= asString >>= fromHex
  rooms <- field "rooms" j >>= arrayOf roomFromJSON
  monsters <- field "monsters" j >>= arrayOf monsterFromJSON
  traps <- field "traps" j >>= arrayOf trapFromJSON
  up <- field "upStairs" j >>= maybeCoordFromJSON
  down <- field "downStairs" j >>= maybeCoordFromJSON
  pure (MkLevel d tiles explored rooms monsters traps up down)

-- Player and messages -----------------------------------------------------

playerToJSON : Player -> JSON
playerToJSON p =
  JObject
    [ ("pos", coordToJSON p.pos)
    , ("hp", jsonInt p.hp)
    , ("maxHp", jsonInt p.maxHp)
    , ("strength", jsonInt p.strength)
    , ("maxStrength", jsonInt p.maxStrength)
    , ("armor", jsonInt p.armor)
    , ("level", jsonInt p.level)
    , ("exp", jsonInt p.exp)
    , ("gold", jsonInt p.gold)
    , ("hunger", jsonInt p.hunger)
    , ("inventory", JArray (map jsonBits32 p.inventory))
    , ("wielded", maybeIdToJSON p.wielded)
    , ("worn", maybeIdToJSON p.worn)
    , ("leftRing", maybeIdToJSON p.leftRing)
    , ("rightRing", maybeIdToJSON p.rightRing)
    , ("weaponDice", jsonInt p.weaponDice)
    , ("weaponSides", jsonInt p.weaponSides)
    , ("weaponBonus", jsonInt p.weaponBonus)
    , ("weaponHitBonus", jsonInt p.weaponHitBonus)
    , ("ringArmor", jsonInt p.ringArmor)
    , ("ringDamage", jsonInt p.ringDamage)
    , ("ringAccuracy", jsonInt p.ringAccuracy)
    , ("ringStrength", jsonInt p.ringStrength)
    , ("statuses", statusesToJSON p.statuses)
    ]

playerFromJSON : JSON -> Maybe Player
playerFromJSON j = do
  pos <- field "pos" j >>= coordFromJSON
  hp <- field "hp" j >>= asInt32
  maxHp <- field "maxHp" j >>= asInt32
  strength <- field "strength" j >>= asInt32
  maxStrength <- field "maxStrength" j >>= asInt32
  armor <- field "armor" j >>= asInt32
  level <- field "level" j >>= asInt32
  exp <- field "exp" j >>= asInt32
  gold <- field "gold" j >>= asInt32
  hunger <- field "hunger" j >>= asInt32
  inventory <- field "inventory" j >>= arrayOf asBits32
  wielded <- field "wielded" j >>= maybeIdFromJSON
  worn <- field "worn" j >>= maybeIdFromJSON
  leftRing <- field "leftRing" j >>= maybeIdFromJSON
  rightRing <- field "rightRing" j >>= maybeIdFromJSON
  weaponDice <- field "weaponDice" j >>= asInt32
  weaponSides <- field "weaponSides" j >>= asInt32
  weaponBonus <- field "weaponBonus" j >>= asInt32
  weaponHitBonus <- case field "weaponHitBonus" j of
                      Nothing => pure weaponBonus
                      Just v => asInt32 v
  ringArmor <- field "ringArmor" j >>= asInt32
  ringDamage <- field "ringDamage" j >>= asInt32
  ringAccuracy <- field "ringAccuracy" j >>= asInt32
  ringStrength <- field "ringStrength" j >>= asInt32
  statuses <- field "statuses" j >>= statusesFromJSON
  pure (MkPlayer pos hp maxHp strength maxStrength armor level exp gold
                  hunger inventory wielded worn leftRing rightRing
                  weaponDice weaponSides weaponBonus weaponHitBonus
                  ringArmor ringDamage ringAccuracy ringStrength statuses)

messageToJSON : Message -> JSON
messageToJSON m =
  JObject
    [ ("turn", jsonInt m.turn)
    , ("kind", JString (messageKindText m.kind))
    , ("key", JString m.key)
    , ("args", JArray (map JString m.args))
    , ("text", JString m.text)
    ]

||| `key` and `args` are optional so saves written before the message
||| catalog still load.  Those messages keep `key = ""` and always render
||| their stored English `text`.
messageFromJSON : JSON -> Maybe Message
messageFromJSON j = do
  turn <- field "turn" j >>= asInt32
  kind <- field "kind" j >>= asString >>= messageKindFromText
  text <- field "text" j >>= asString
  key <- optionalString "key" j
  args <- optionalStrings "args" j
  pure (MkMessage turn kind key args text)
  where
    optionalString : String -> JSON -> Maybe String
    optionalString name obj =
      case field name obj of
        Nothing => Just ""
        Just (JString value) => Just value
        Just _ => Nothing
    optionalStrings : String -> JSON -> Maybe (List String)
    optionalStrings name obj =
      case field name obj of
        Nothing => Just []
        Just value => arrayOf asString value

-- Validation ---------------------------------------------------------------

maxOf : List Bits32 -> Bits32
maxOf = foldl max 0

ids : List Item -> List Bits32
ids = map (.id)

monsterIds : List Level -> List Bits32
monsterIds ls = concatMap (map (.id) . monsters) ls

validStatuses : List Status -> Bool
validStatuses ss =
  length (nub (map (.statusKind) ss)) == length ss
  && all (\s => s.remaining >= 0) ss

playerStatusKinds : List StatusKind
playerStatusKinds =
  [Confused, Blinded, Hasted, SeeInvisible, DetectMonsters, DetectFood,
   DetectMagic, Invisible, Held, Sleeping, Hallucinating, Levitated,
   ConfuseNext, Fainted]

monsterStatusKinds : List StatusKind
monsterStatusKinds =
  [Confused, Held, Slowed, Hasted, Mimicking, Cancelled]

durationWithin : Int32 -> Int32 -> Int32 -> Bool
durationWithin n lo hi = n >= lo && n <= hi

||| A player status is stored with the maximum duration its source can
||| give: `spread(20)` 19..20, `spread(850)` 808..892, `spread(30)`
||| 29..31, haste 4..7, scroll sleep 5..9, trap sleep 6, trap hold 4,
||| monster freeze 3, potions/scrolls with fixed 2 or 20, and fainting
||| 2..11.  `tickStatuses` only decrements them, so the remaining count
||| runs from 1 to that source maximum.  `ConfuseNext` is not ticked.
playerStatusRemainingOk : Status -> Bool
playerStatusRemainingOk s =
  case s.statusKind of
    Confused => durationWithin s.remaining 1 20
    Blinded => durationWithin s.remaining 1 892
    Hasted => durationWithin s.remaining 1 7
    SeeInvisible => durationWithin s.remaining 1 892
    DetectMonsters => durationWithin s.remaining 1 20
    DetectFood => durationWithin s.remaining 1 2
    DetectMagic => durationWithin s.remaining 1 2
    Invisible => durationWithin s.remaining 1 20
    Held => durationWithin s.remaining 1 4
    Sleeping => durationWithin s.remaining 1 9
    Hallucinating => durationWithin s.remaining 1 892
    Levitated => durationWithin s.remaining 1 31
    ConfuseNext => s.remaining == 1
    Fainted => durationWithin s.remaining 1 11
    _ => False

monsterStatusRemainingOk : Status -> Bool
monsterStatusRemainingOk s =
  case s.statusKind of
    Confused => s.remaining == 0
    Held => s.remaining == 1
    Mimicking => s.remaining == 1
    Cancelled => s.remaining == 1
    Hasted => s.remaining >= 1 && s.remaining <= 20
    Slowed => s.remaining >= 1 && s.remaining <= 20
    _ => False

findItemById : ItemId -> List Item -> Maybe Item
findItemById iid = find (\i => i.id == iid)

equippedItem : Maybe ItemId -> List Item -> Maybe (Maybe Item)
equippedItem Nothing _ = Just Nothing
equippedItem (Just iid) items = map Just (findItemById iid items)

weaponProfile : Maybe Item -> Maybe (Int32, Int32, Int32, Int32)
weaponProfile Nothing =
  let (d, s) = unarmedDamage
  in Just (d, s, 0, 0)
weaponProfile (Just it) =
  case it.kind of
    Weapon w =>
      let (d, s) = weaponDamage w
      in Just (d, s, it.hitBonus, it.enchant)
    _ => Nothing

armorClassFor : Maybe Item -> Maybe Int32
armorClassFor Nothing = Just 10
armorClassFor (Just it) =
  case it.kind of
    Armor a => Just (armorValue a - it.enchant)
    _ => Nothing

ringBonuses : Maybe Item -> Maybe (Int32, Int32, Int32, Int32)
ringBonuses Nothing = Just (0, 0, 0, 0)
ringBonuses (Just it) =
  case it.kind of
    Ring RingProtection => Just (it.enchant, 0, 0, 0)
    Ring RingIncreaseDamage => Just (0, it.enchant, 0, 0)
    Ring RingDexterity => Just (0, 0, it.enchant, 0)
    Ring RingAddStrength => Just (0, 0, 0, it.enchant)
    Ring _ => Just (0, 0, 0, 0)
    _ => Nothing

equipmentConsistent : Player -> List Item -> Bool
equipmentConsistent p items =
  case (equippedItem p.wielded items, equippedItem p.worn items,
        equippedItem p.leftRing items, equippedItem p.rightRing items) of
    (Just mw, Just ma, Just ml, Just mr) =>
      case (weaponProfile mw, armorClassFor ma,
            ringBonuses ml, ringBonuses mr) of
        (Just (d, s, hit, dmg), Just ac, Just (la, ld, lacc, ls),
         Just (ra, rd, racc, rs)) =>
          distinctRings
          && p.weaponDice == d && p.weaponSides == s
          && p.weaponBonus == dmg && p.weaponHitBonus == hit
          && p.armor == ac
          && p.ringArmor == la + ra && p.ringDamage == ld + rd
          && p.ringAccuracy == lacc + racc && p.ringStrength == ls + rs
        _ => False
    _ => False
  where
    distinctRings : Bool
    distinctRings =
      case (p.leftRing, p.rightRing) of
        (Just l, Just r) => l /= r
        _ => True

validPlayer : Game -> Bool
validPlayer g =
  let p = g.player
      packIds = map (.id) (filter (\i => i.location == InPack) g.items)
      inPack = \i => elem i packIds
      inInventory = \i => elem i p.inventory
      equipped : List (Maybe Bits32)
      equipped = [p.wielded, p.worn, p.leftRing, p.rightRing]
  in inBounds p.pos
     && maybe False (\t => walkable t || openable t)
                  (tileAt (currentLevel g).tiles p.pos)
     && p.maxHp >= 1 && p.hp >= 0 && p.hp <= p.maxHp
     && p.maxStrength >= 1
     && p.strength >= 0 && p.strength <= p.maxStrength
     && p.gold >= 0 && p.hunger >= starvingDeathAt
     && p.hunger <= stomachSize
     && p.level >= 1 && p.level <= 21 && p.exp >= 0
     && p.exp >= expForLevel p.level
     && (p.level == 21 || p.exp < expForNext p.level)
     && length p.inventory <= maxPack
     && length (nub p.inventory) == length p.inventory
     && all inPack p.inventory
     && all (\m => maybe True (\i => inInventory i && inPack i) m) equipped
     && not (any (\m : Monster => m.pos == p.pos)
                 (currentLevel g).monsters)
     && equipmentConsistent p g.items
     && validStatuses p.statuses
     && all (\s => elem s.statusKind playerStatusKinds
                    && playerStatusRemainingOk s) p.statuses

monsterHpInRange : Monster -> Bool
monsterHpInRange m =
  let lvl = (monsterSpec m.kind).level
  in m.maxHp >= lvl && m.maxHp <= lvl * 8

validRoom : Room -> Bool
validRoom r =
  r.x >= 0 && r.y >= 0
  && r.w > 0 && r.h > 0
  && r.w <= 80 && r.h <= 22
  && r.x <= 80 - r.w
  && r.y <= 22 - r.h

roomsDisjoint : List Room -> Bool
roomsDisjoint [] = True
roomsDisjoint (r :: rest) =
  not (any (roomsOverlap r) rest) && roomsDisjoint rest

stairsConsistent : Level -> Bool
stairsConsistent lvl =
  let upOk =
        case lvl.upStairs of
          Just c => tileAt lvl.tiles c == Just (Stairs Up)
          Nothing => False
      downOk =
        case lvl.downStairs of
          Just c => lvl.depth < 26
                    && tileAt lvl.tiles c == Just (Stairs Down)
          Nothing => lvl.depth == 26
  in upOk && downOk

validLevels : Game -> Bool
validLevels g =
  let depths = map (\l : Level => l.depth) g.levels
      found = \d => any (\l : Level => l.depth == d) g.levels
      levelCount = cast {to = Int32} (length g.levels)
  in not (null g.levels)
     && length (nub depths) == length depths
     && all (\d => d >= 1 && d <= 26) depths
     -- The dungeon is a ladder: reaching depth n visits every level from 1
     -- to n, so the stored depths must be exactly 1..levelCount.
     && all (\d => d <= levelCount) depths
     && found g.depth
     && (currentLevel g).depth == g.depth
     && all (\l => all validRoom l.rooms
                && roomsDisjoint l.rooms
                && all (\m => inBounds m.pos && m.maxHp >= 1
                               && m.hp >= 1 && m.hp <= m.maxHp
                               && monsterHpInRange m
                               && maybe False walkable
                                    (tileAt l.tiles m.pos)) l.monsters
                && all (\t : Trap => inBounds t.pos
                                    && (case tileAt l.tiles t.pos of
                                           Just Floor => True
                                           Just Corridor => True
                                           _ => False)
                                    && (not t.revealed
                                        || getBit t.pos.x t.pos.y l.explored))
                       l.traps
                && length (nub (map (\m => m.pos) l.monsters))
                   == length l.monsters
                && length (nub (map (\t : Trap => t.pos) l.traps))
                   == length l.traps
                && all (\m => validStatuses m.statuses
                              && all (\s => elem s.statusKind
                                                 monsterStatusKinds
                                             && monsterStatusRemainingOk s)
                                      m.statuses) l.monsters
                && all (\m => not (isMimicking m)
                               || hasAbility MimicObject m.kind) l.monsters
                && all (\m => not (isMimicking m && isCancelled m)
                               && (not (any (\s : Status =>
                                               s.statusKind == Held)
                                           m.statuses)
                                   || m.state == Chasing)) l.monsters
                && maybe False (\c => inBounds c
                                      && any (\r : Room => roomContains r c)
                                             l.rooms)
                              l.upStairs
                && maybe True (\c => inBounds c
                                     && any (\r : Room => roomContains r c)
                                            l.rooms)
                              l.downStairs
                && maybe False (\c => getBit c.x c.y l.explored) l.upStairs
                && (l.depth == g.depth
                    || maybe True (\c => getBit c.x c.y l.explored)
                                  l.downStairs)
                && stairsConsistent l)
             g.levels

wandChargeOk : ItemKind -> Int32 -> Bool
wandChargeOk (Wand WandLight) c = c >= 0 && c <= 19
wandChargeOk (Wand _) c = c >= 0 && c <= 7
wandChargeOk _ c = c == 0

statRingEnchantOk : Int32 -> Bool
statRingEnchantOk c = c == -1 || c == 1 || c == 2

ringEnchantOk : RingKind -> Int32 -> Bool
ringEnchantOk RingProtection c = statRingEnchantOk c
ringEnchantOk RingAddStrength c = statRingEnchantOk c
ringEnchantOk RingDexterity c = statRingEnchantOk c
ringEnchantOk RingIncreaseDamage c = statRingEnchantOk c
ringEnchantOk _ c = c == 0

itemCountOk : Item -> Bool
itemCountOk i =
  case i.kind of
    Gold => i.count >= 1 && i.count <= 260
    Weapon w => if isMissileStack w then i.count >= 1 else i.count == 1
    _ => i.count == 1

ringCursedOk : RingKind -> Int32 -> Bool -> Bool
ringCursedOk RingProtection e c = e == -1 || not c
ringCursedOk RingAddStrength e c = e == -1 || not c
ringCursedOk RingDexterity e c = e == -1 || not c
ringCursedOk RingIncreaseDamage e c = e == -1 || not c
ringCursedOk RingAggravateMonster _ _ = True
ringCursedOk RingTeleportation _ _ = True
ringCursedOk _ _ c = not c

itemFlagsOk : Item -> Bool
itemFlagsOk i =
  let curseOk = case i.kind of
                  Weapon _ => not i.cursed
                              || (i.enchant <= -1 && i.hitBonus == i.enchant)
                  Armor _ => not i.cursed || i.enchant <= -1
                  Ring r => ringCursedOk r i.enchant i.cursed
                  _ => not i.cursed
      armorOk = case i.kind of
                  Armor _ => True
                  _ => not i.protected
  in curseOk && armorOk

atMostOneAmulet : List Item -> Bool
atMostOneAmulet items =
  length (filter (\i => i.kind == Amulet) items) <= 1

goldNotPacked : List Item -> Bool
goldNotPacked items =
  all (\i => case (i.kind, i.location) of
                (Gold, InPack) => False
                _ => True) items

validItems : Game -> Bool
validItems g =
  let itemIds = ids g.items
      monIds = monsterIds g.levels
      levelDepths = map (\l : Level => l.depth) g.levels
      packIds = map (.id) (filter (\i => i.location == InPack) g.items)
      floorOk = \d, c =>
        case find (\l : Level => l.depth == d) g.levels of
          Just l => maybe False walkable (tileAt l.tiles c)
          Nothing => False
  in length (nub itemIds) == length itemIds
     && atMostOneAmulet g.items
     && goldNotPacked g.items
     && all itemCountOk g.items
     && all (\i => wandChargeOk i.kind i.charges) g.items
     && all itemFlagsOk g.items
     && all (\i => case i.kind of
                      Weapon _ => i.enchant >= -3
                      Armor _ => True
                      Ring r => ringEnchantOk r i.enchant
                      _ => i.enchant == 0) g.items
     && all (\i => case i.kind of
                      Weapon _ => i.hitBonus >= -3
                      _ => i.hitBonus == 0) g.items
     && all (\i => case i.location of
                     OnFloor d c => elem d levelDepths && inBounds c
                                    && floorOk d c
                     InPack => elem i.id g.player.inventory
                               && elem i.id g.foundItems
                     CarriedBy m => elem m monIds) g.items
     && all (\i => elem i packIds) g.player.inventory
     && all (\i => elem i itemIds) g.player.inventory
     && length (nub monIds) == length monIds

knownKindOk : ItemKind -> Bool
knownKindOk k =
  case k of
    Food _ => False
    Gold => False
    Amulet => False
    _ => True

validKnowledge : Game -> Bool
validKnowledge g =
  length (nub g.knownKinds) == length g.knownKinds
  && all knownKindOk g.knownKinds
  && validAppearances g.appearances

validCounters : Game -> Bool
validCounters g =
  let itemIds = ids g.items
      monIds = monsterIds g.levels
  in g.nextItemId > maxOf itemIds && g.nextMonsterId > maxOf monIds
     && length (nub g.foundItems) == length g.foundItems
     && all (\i => i < g.nextItemId) g.foundItems

||| Message log turns must be newest-first: equal or decreasing turns.
nonIncreasing : List Turn -> Bool
nonIncreasing [] = True
nonIncreasing [_] = True
nonIncreasing (x :: rest@(y :: _)) = x >= y && nonIncreasing rest

validMessages : Game -> Bool
validMessages g =
  length g.messages <= 200
  && all (\m : Message => m.turn >= 0 && m.turn <= g.turn) g.messages
  && nonIncreasing (map (.turn) g.messages)

validOutcome : Game -> Bool
validOutcome g =
  case g.over of
    Just (Dead Starved) =>
      g.player.hp == 0 && g.player.hunger == starvingDeathAt
    Just (Dead (KilledBy kind)) =>
      g.player.hp == 0 && g.player.hunger > starvingDeathAt
      && any (\m : Monster => m.kind == kind
                          && (hasAbility FireBreath m.kind
                              || canStrike g m.pos g.player.pos))
             (currentLevel g).monsters
    Just (Dead (KilledByTrap kind)) =>
      g.player.hp == 0 && g.player.hunger > starvingDeathAt
      && (kind == ArrowTrap || kind == DartTrap
          || (kind == TrapDoor && g.depth == 26))
      && any (\t : Trap => t.kind == kind
                          && t.pos == g.player.pos && t.revealed)
             (currentLevel g).traps
    Just (Dead (OtherDeath reason)) =>
      reason == "killed by a bolt"
      && g.player.hp == 0 && g.player.hunger > starvingDeathAt
    Just (Dead _) =>
      False
    Just Won =>
      g.player.hp >= 1
      && g.player.hunger > starvingDeathAt
      && g.depth == 1
      && (currentLevel g).upStairs == Just g.player.pos
      && any (\i : Item => i.kind == Amulet && i.location == InPack) g.items
    Nothing =>
      g.player.hp >= 1 && g.player.hunger > starvingDeathAt

visibleWithinExplored : Game -> Bool
visibleWithinExplored g =
  let lvl = currentLevel g
  in all (\(v, e) => (v .&. complement e) == 0)
         (zip g.visible lvl.explored)

playerCellExplored : Game -> Bool
playerCellExplored g =
  getBit g.player.pos.x g.player.pos.y (currentLevel g).explored

flytrapHoldConsistent : Game -> Bool
flytrapHoldConsistent g =
  not g.flytrapHold
  || any (\m : Monster => m.kind == VenusFlytrap) (currentLevel g).monsters

public export
validGame : Game -> Bool
validGame g =
  g.turn >= 0
  && g.quietTurns >= 0 && g.quietTurns <= g.turn
  && g.noFood >= 0 && g.noFood <= g.depth
  && g.vfHits >= 0
  && g.depth >= 1 && g.depth <= 26
  && visibleWithinExplored g
  && playerCellExplored g
  && validMessages g
  && (case g.previousRoom of
        Nothing => True
        Just r => elem r (currentLevel g).rooms)
  && validPlayer g
  && validOutcome g
  && validLevels g
  && validItems g
  && validKnowledge g
  && validCounters g
  && flytrapHoldConsistent g

-- Game ---------------------------------------------------------------------

public export
gameToJSON : Game -> JSON
gameToJSON g =
  JObject
    [ ("seed", JString (seedHex g.seed))
    , ("rng", JString (stateHex g.rng))
    , ("turn", jsonInt g.turn)
    , ("quietTurns", jsonInt g.quietTurns)
    , ("depth", jsonInt g.depth)
    , ("noFood", jsonInt g.noFood)
    , ("vfHits", jsonInt g.vfHits)
    , ("flytrapHold", JBoolean g.flytrapHold)
    , ("previousRoom", maybe JNull roomToJSON g.previousRoom)
    , ("player", playerToJSON g.player)
    , ("levels", JArray (map levelToJSON g.levels))
    , ("items", JArray (map itemToJSON g.items))
    , ("foundItems", JArray (map jsonBits32 g.foundItems))
    , ("nextMonsterId", jsonBits32 g.nextMonsterId)
    , ("nextItemId", jsonBits32 g.nextItemId)
    , ("knownKinds", JArray (map (JString . itemKindText) g.knownKinds))
    , ("appearances", JArray (map appearanceToJSON g.appearances))
    , ("messages", JArray (map messageToJSON g.messages))
    , ("over", maybe (JNull) gameOverToJSON g.over)
    , ("visible", JString (bitsetHex g.visible))
    ]
  where
    appearanceToJSON : (ItemKind, String) -> JSON
    appearanceToJSON (k, name) =
      JObject [("kind", JString (itemKindText k)), ("name", JString name)]

appearanceFromJSON : JSON -> Maybe (ItemKind, String)
appearanceFromJSON j = do
  k <- field "kind" j >>= asString >>= itemKindFromText
  name <- field "name" j >>= asString
  pure (k, name)

public export
gameFromJSON : JSON -> Maybe Game
gameFromJSON j = do
  seed <- field "seed" j >>= asString >>= seedFromHex
  rng <- field "rng" j >>= asString >>= stateFromHex
  turn <- field "turn" j >>= asInt32
  quietTurns <- case field "quietTurns" j of
                  Nothing => pure 0
                  Just v => asInt32 v
  depth <- field "depth" j >>= asInt32
  noFood <- case field "noFood" j of
              Nothing => pure 0
              Just v => asInt32 v
  vfHits <- case field "vfHits" j of
              Nothing => pure 0
              Just v => asInt32 v
  flytrapHold <- case field "flytrapHold" j of
                   Nothing => pure False
                   Just v => asBool v
  previousRoom <- case field "previousRoom" j of
                    Nothing => pure Nothing
                    Just JNull => pure Nothing
                    Just v => map Just (roomFromJSON v)
  player <- field "player" j >>= playerFromJSON
  levels <- field "levels" j >>= arrayOf levelFromJSON
  items <- field "items" j >>= arrayOf itemFromJSON
  foundItems <- case field "foundItems" j of
                  Nothing => pure []
                  Just v => arrayOf asBits32 v
  nextMonsterId <- field "nextMonsterId" j >>= asBits32
  nextItemId <- field "nextItemId" j >>= asBits32
  knownKinds <- field "knownKinds" j >>= arrayOf (asString >=> itemKindFromText)
  appearances <- field "appearances" j >>= arrayOf appearanceFromJSON
  messages <- field "messages" j >>= arrayOf messageFromJSON
  over <- field "over" j >>= maybeGameOverFromJSON
  visible <- field "visible" j >>= asString >>= fromHex
  let g = MkGame seed rng turn quietTurns depth noFood vfHits
                  flytrapHold previousRoom
                  player levels items foundItems
                  nextMonsterId nextItemId knownKinds appearances
                  messages over visible
  if validGame g then Just g else Nothing
  where
    maybeGameOverFromJSON : JSON -> Maybe (Maybe GameOver)
    maybeGameOverFromJSON JNull = Just Nothing
    maybeGameOverFromJSON j = Just <$> gameOverFromJSON j

-- File format --------------------------------------------------------------

public export
saveToJSON : SaveKind -> String -> Game -> JSON
saveToJSON kind savedAt g =
  JObject
    [ ("schema", JString saveFileSchema)
    , ("kind", JString (show kind))
    , ("gameVersion", JString version)
    , ("savedAt", JString savedAt)
    , ("game", gameToJSON g)
    ]

public export
saveFromJSON : JSON -> Maybe SaveFile
saveFromJSON j = do
  schema <- field "schema" j >>= asString
  if schema /= saveFileSchema
     then Nothing
     else do
       kind <- field "kind" j >>= asString >>= saveKindFromText
       gameVersion <- field "gameVersion" j >>= asString
       if gameVersion /= version
          then Nothing
          else do
            savedAt <- field "savedAt" j >>= asString
            if null savedAt
               then Nothing
               else do
                 g <- field "game" j >>= gameFromJSON
                 pure (MkSaveFile kind savedAt g)

public export
saveToText : SaveKind -> String -> Game -> String
saveToText kind savedAt g = format 2 (saveToJSON kind savedAt g) ++ "\n"

public export
saveFromText : String -> Maybe SaveFile
saveFromText text = parse text >>= saveFromJSON

-- Timestamp ---------------------------------------------------------------

pad2 : Int32 -> String
pad2 n = if n < 10 then "0" ++ show n else show n

formatTime : Time.Tm -> String
formatTime t =
  show (t.tmYear + 1900) ++ "-" ++ pad2 (t.tmMon + 1) ++ "-"
  ++ pad2 t.tmMday ++ "T" ++ pad2 t.tmHour ++ ":" ++ pad2 t.tmMin
  ++ ":" ++ pad2 t.tmSec ++ "Z"

currentTimestamp : IO String
currentTimestamp = do
  seconds <- Time.time
  case !(Time.gmtime seconds) of
    Left _ => pure "1970-01-01T00:00:00Z"
    Right t => pure (formatTime t)

-- Atomic write -------------------------------------------------------------

writeAll : FD.FileDesc -> String -> IO Bool
writeAll fd s = do
  result <- Posix.String.write fd s
  case result of
    Left _ => pure False
    -- A short write to a regular file is exceptional.  Treat it as a failed
    -- save instead of retrying with character offsets that would not match
    -- the byte count returned by write(2).
    Right n => pure (n >= cast (byteLength s))

parentDir : String -> String
parentDir path =
  case span (/= '/') (reverse (unpack path)) of
    (_, '/' :: revDir) => pack (reverse revDir)
    _ => "."

syncDirectory : String -> IO ()
syncDirectory dir = do
  result <- Posix.openFile dir Posix.O_RDONLY 0
  case result of
    Left _ => pure ()
    Right fd => do
      _ <- Posix.fsync fd
      _ <- FD.close fd
      pure ()

atomicWrite : String -> String -> IO Bool
atomicWrite path contents = do
  pid <- Process.getpid
  let tmp = path ++ ".tmp." ++ show pid
  _ <- File.removeFile tmp
  opened <- Posix.openFile tmp
              (Posix.O_WRONLY .|. Posix.O_CREAT .|. Posix.O_TRUNC)
              420
  case opened of
    Left _ => pure False
    Right fd => do
      written <- writeAll fd contents
      synced <- if written
                   then do r <- Posix.fsync fd
                           pure (case r of
                                   Left _ => False
                                   Right _ => True)
                   else pure False
      _ <- FD.close fd
      if not synced
         then do _ <- File.removeFile tmp
                 pure False
         else do
           _ <- Stdio.rename path (path ++ ".bak")
           renamed <- Stdio.rename tmp path
           case renamed of
             Left _ => do _ <- File.removeFile tmp
                          pure False
             Right _ => do syncDirectory (parentDir path)
                           pure True

-- Session lock -------------------------------------------------------------

data LockState = NoLock | LockedBy Int32 | DamagedLock

lockStateAt : String -> IO LockState
lockStateAt path = do
  result <- File.readFile path
  case result of
    Left _ => pure NoLock
    Right text =>
      case parse text >>= field "pid" >>= asInt32 of
        Just pid => pure (LockedBy pid)
        Nothing => pure DamagedLock

%foreign "CExpr:(kill($1, 0)),libc,signal.h"
prim__probeProcess : Int32 -> PrimIO Int32

||| A process exists when signal 0 is accepted, or when it exists but belongs
||| to another user (`EPERM`).  `ESRCH` is the only proof of absence.
processAlive : Int32 -> IO Bool
processAlive pid = do
  result <- primIO (prim__probeProcess pid)
  if result == 0
     then pure True
     else do
       e <- errno
       pure (not (e == ESRCH))

writeLockAt : String -> IO Bool
writeLockAt path = do
  pid <- Process.getpid
  stamp <- currentTimestamp
  let payload : JSON
      payload = JObject
        [ ("pid", jsonInt (cast pid))
        , ("startedAt", JString stamp)
        ]
  result <- File.writeFile path (format 2 payload ++ "\n")
  case result of
    Left _ => pure False
    Right _ => pure True

||| Claim `path` for this process.  A lock whose PID is gone, or whose JSON is
||| unreadable, is stale and replaced.  A live PID keeps the lock.
public export
acquireLockAt : String -> IO Bool
acquireLockAt path = do
  state <- lockStateAt path
  case state of
    LockedBy pid => do
      alive <- processAlive pid
      if alive then pure False else claim
    _ => claim
  where
    claim : IO Bool
    claim = do
      _ <- File.removeFile path
      writeLockAt path

||| Remove the lock only when it still names this process.
public export
releaseLockAt : String -> IO ()
releaseLockAt path = do
  state <- lockStateAt path
  me <- Process.getpid
  let mine : Int32
      mine = cast me
  case state of
    LockedBy pid =>
      if pid == mine
         then do _ <- File.removeFile path
                 pure ()
         else pure ()
    DamagedLock => do _ <- File.removeFile path
                      pure ()
    NoLock => pure ()

public export
acquireSessionLock : IO Bool
acquireSessionLock = do
  ensureDataDir
  sessionLockFile >>= acquireLockAt

public export
releaseSessionLock : IO ()
releaseSessionLock = sessionLockFile >>= releaseLockAt

-- Public IO ----------------------------------------------------------------

public export
saveGameAt : String -> SaveKind -> Game -> IO Bool
saveGameAt path kind g = do
  stamp <- currentTimestamp
  atomicWrite path (saveToText kind stamp g)

public export
loadSaveAt : String -> IO (Maybe SaveFile)
loadSaveAt path = do
  result <- File.readFile path
  case result of
    Left _ => pure Nothing
    Right text => pure (saveFromText text)

public export
saveGame : SaveKind -> Game -> IO Bool
saveGame kind g = do
  ensureDataDir
  path <- saveFile
  saveGameAt path kind g

public export
loadSave : IO (Maybe SaveFile)
loadSave = saveFile >>= loadSaveAt

public export
autoSave : Game -> IO Bool
autoSave g = do
  ensureDataDir
  path <- autosaveFile
  saveGameAt path Autosave g

public export
loadAutosave : IO (Maybe SaveFile)
loadAutosave = autosaveFile >>= loadSaveAt

public export
deleteSave : IO ()
deleteSave = do
  path <- saveFile
  _ <- File.removeFile path
  pure ()

public export
deleteAutosave : IO ()
deleteAutosave = do
  path <- autosaveFile
  _ <- File.removeFile path
  pure ()
