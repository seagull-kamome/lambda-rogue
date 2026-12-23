||| M4 tests: scrolls, wands, rings, throwing, monster statuses and
||| per-run item appearances.
|||
||| The item tables are still provisional, so these tests pin down the
||| contract and the deterministic RNG plumbing rather than claiming
||| fidelity to Rogue 5.4.4.
module M4Test

import Data.List
import Data.Maybe
import LambdaRogue.Core.Bitset
import LambdaRogue.Core.Combat
import LambdaRogue.Core.Dungeon
import LambdaRogue.Core.Game
import LambdaRogue.Core.Geometry
import LambdaRogue.Core.Item
import LambdaRogue.Core.Monster
import LambdaRogue.Core.Rng
import LambdaRogue.Core.Survival
import LambdaRogue.Core.Types
import System

check : String -> Bool -> IO ()
check name ok =
  if ok
     then putStrLn ("ok   " ++ name)
     else do
       putStrLn ("FAIL " ++ name)
       exitFailure

contains : String -> String -> Bool
contains needle hay = isInfixOf (unpack needle) (unpack hay)

hasMessage : String -> Outcome -> Bool
hasMessage text out = any (\m => m.text == text) out.messages

hasMessageContaining : String -> Outcome -> Bool
hasMessageContaining text out = any (\m => contains text m.text) out.messages

hasEvent : (Event -> Bool) -> Outcome -> Bool
hasEvent p out = any p out.events

||| Find a seed whose ordinary object draw is food.  Deterministic and
||| used only by the no-food counter checks.
firstFoodSeed : Bits64 -> Bits64
firstFoodSeed s =
  if isFoodKind (fst (randomItemKind (fromSeed s)))
     then s
     else firstFoodSeed (s + 1)

setPlayerStats : (Player -> Player) -> Game -> Game
setPlayerStats f g =
  let p : Player
      p = f g.player
  in { player := p } g

withoutMonsters : Game -> Game
withoutMonsters g =
  let lvl0 = currentLevel g
      lvl : Level
      lvl = { monsters := [] } lvl0
  in updateCurrentLevel (const lvl) g

||| Seeds for the dart-trap outcomes at player level 1, AC 10:
||| hit, miss, hit with a failed poison save, hit with a successful one.
dartHitSeed : Bits64
dartHitSeed = 0

dartMissSeed : Bits64
dartMissSeed = 1

dartPoisonsSeed : Bits64
dartPoisonsSeed = 0

dartSavedSeed : Bits64
dartSavedSeed = 8

||| A monster used by the beam-wand tests.
beamTestMonster : MonsterKind -> Monster
beamTestMonster k = MkMonster 1 k (MkCoord 6 5) 100 100 Awake []

||| Find the first seed whose magic saving throw fails (or succeeds) for
||| the given kind.  The beam tests pin the outcome this way instead of
||| assuming every bolt connects.
failedMagicSaveSeed : MonsterKind -> Bits64 -> Bits64
failedMagicSaveSeed k s =
  if fst (monsterMagicSave (beamTestMonster k) (fromSeed s))
     then failedMagicSaveSeed k (s + 1)
     else s

successfulMagicSaveSeed : MonsterKind -> Bits64 -> Bits64
successfulMagicSaveSeed k s =
  if fst (monsterMagicSave (beamTestMonster k) (fromSeed s))
     then s
     else successfulMagicSaveSeed k (s + 1)

||| Find a seed where a dragon saves against the first bolt and the emu
||| behind it fails, so the bolt passes through to the second monster.
piercingBeamSeed : Bits64 -> Bits64
piercingBeamSeed s =
  let first = beamTestMonster Dragon
      second = MkMonster 2 Emu (MkCoord 8 5) 100 100 Awake []
      (savedFirst, rng1) = monsterMagicSave first (fromSeed s)
      (savedSecond, _) = monsterMagicSave second rng1
  in if savedFirst && not savedSecond
        then s
        else piercingBeamSeed (s + 1)

setMonster : Monster -> Game -> Game
setMonster m g =
  let lvl0 = currentLevel g
      lvl : Level
      lvl = { monsters := [m] } lvl0
  in updateCurrentLevel (const lvl) g

setMonsters : List Monster -> Game -> Game
setMonsters ms g =
  updateCurrentLevel (\l => { monsters := ms } l) g

setTraps : List Trap -> Game -> Game
setTraps ts g =
  updateCurrentLevel (\l => { traps := ts } l) g

setItems : List Item -> Game -> Game
setItems xs g = { items := xs } g

floorItem : ItemId -> ItemKind -> Coord -> Int32 -> Bool -> Item
floorItem iid kind c ench cursed =
  let hit = case kind of
              Weapon _ => ench
              _ => 0
  in MkItem iid kind (OnFloor 1 c) 1 ench cursed 0 False hit

addToPack : List Item -> Game -> Game
addToPack items g =
  let p : Player
      p = { inventory := map (.id) items ++ g.player.inventory } g.player
  in { items := g.items ++ items, player := p } g

withStatus : StatusKind -> Int32 -> Game -> Game
withStatus k turns =
  setPlayerStats (\p => { statuses := MkStatus k turns :: p.statuses } p)

monsterAtCoord : Coord -> Game -> Maybe Monster
monsterAtCoord c g = find (\m => m.pos == c) (currentLevel g).monsters

monsterHas : StatusKind -> Monster -> Bool
monsterHas k m = any (\s => s.statusKind == k) m.statuses

monsterById : MonsterId -> Game -> Maybe Monster
monsterById i g = find (\m => m.id == i) (currentLevel g).monsters

scroll : ItemId -> ScrollKind -> Item
scroll iid k = MkItem iid (Scroll k) InPack 1 0 False 0 False 0

wand : ItemId -> WandKind -> Int32 -> Item
wand iid k charges = MkItem iid (Wand k) InPack 1 0 False charges False 0

ring : ItemId -> RingKind -> Int32 -> Bool -> Item
ring iid k ench cursed = MkItem iid (Ring k) InPack 1 ench cursed 0 False 0

weapon : ItemId -> WeaponKind -> Int32 -> Bool -> Item
weapon iid k ench cursed = MkItem iid (Weapon k) InPack 1 ench cursed 0 False ench

armor : ItemId -> ArmorKind -> Int32 -> Bool -> Item
armor iid k ench cursed = MkItem iid (Armor k) InPack 1 ench cursed 0 False 0

potion : ItemId -> PotionKind -> Item
potion iid k = MkItem iid (Potion k) InPack 1 0 False 0 False 0

base : Game
base = withoutMonsters sampleGame

sameState : Rng -> Rng -> Bool
sameState a b = stateHex a == stateHex b

appearanceTests : IO ()
appearanceTests = do
  let (a1, r1) = rollAppearances (fromSeed 12345)
      (a2, r2) = rollAppearances (fromSeed 12345)
      (a3, r3) = rollAppearances (fromSeed 54321)
      g1 = newGame 12345
      g2 = newGame 12345
  check "appearance shuffling is deterministic"
    (a1 == a2 && sameState r1 r2)
  check "different seeds give different appearance mappings"
    (a1 /= a3)
  check "a run stores one appearance per item kind"
    (length g1.appearances == 60)
  check "newGame is deterministic"
    (g1.appearances == g2.appearances && sameState g1.rng g2.rng)
  check "appearanceOf uses the run mapping"
    (appearanceOf g1 (Potion PotionHealing)
     == fromMaybe "" (lookup (Potion PotionHealing) g1.appearances))

  let sc = scroll 200 ScrollMagicMapping
      gSc = addToPack [sc] g1
  check "an unidentified scroll shows a run-specific label"
    (contains "scroll labeled" (itemDisplayNameIn gSc sc))
  let gKnown : Game
      gKnown = { knownKinds := Scroll ScrollMagicMapping :: gSc.knownKinds } gSc
  check "a known scroll shows its real name"
    (itemDisplayNameIn gKnown sc == "scroll of magic mapping")

  let wandItem = fst (makeItem 10 201 (Wand WandLightning) (MkCoord 1 1)
                        (fromSeed 77))
  check "ordinary wands start with 3..7 charges"
    (wandItem.charges >= 3 && wandItem.charges <= 7)
  let lightWand = fst (makeItem 10 202 (Wand WandLight) (MkCoord 1 1)
                        (fromSeed 77))
  check "a wand of light starts with 10..19 charges"
    (lightWand.charges >= 10 && lightWand.charges <= 19)
  check "an unidentified wand hides its charges"
    (not (contains "charges" (itemDisplayNameIn base wandItem)))
  let gWandKnown : Game
      gWandKnown = { knownKinds := Wand WandLightning :: base.knownKinds } base
  check "a known wand shows its remaining charges"
    (contains "charges" (itemDisplayNameIn gWandKnown wandItem))

  check "the depth-1 pool contains scrolls, wands and rings"
    (elem (Scroll ScrollConfuseMonster) (itemPool 1)
     && elem (Wand WandLight) (itemPool 1)
     && elem (Ring RingProtection) (itemPool 1))
  check "deep pools contain the deeper item kinds"
    (elem (Scroll ScrollProtectArmor) (itemPool 26)
     && elem (Wand WandCancellation) (itemPool 26)
     && elem (Ring RingMaintainArmor) (itemPool 26))
  check "food generation can produce both rations and slime mold"
    (let kinds = map (\s => fst (randomItemKind (fromSeed s)))
                     (the (List Bits64) [1 .. 300])
     in elem (Just (Food FoodRation)) kinds
        && elem (Just (Food SlimeMold)) kinds)
  check "four foodless levels force the next object to be food"
    (let (kindOpt, noFood', _) = randomItemKindWithFood 4 (fromSeed 9)
     in isFoodKind kindOpt && noFood' == 0)
  check "ordinary food resets the no-food counter"
    (let seed = firstFoodSeed 1
         (kindOpt, noFood', _) = randomItemKindWithFood 3 (fromSeed seed)
     in isFoodKind kindOpt && noFood' == 0)
  check "slime mold sells for the same two gold as a ration"
    (itemGoldValue (Food SlimeMold) == 2)

scrollTests : IO ()
scrollTests = do
  -- Magic mapping reveals the whole level.
  let gMap = addToPack [scroll 300 ScrollMagicMapping] base
      outMap = step (Read 300) gMap
  check "reading a scroll consumes a turn" outMap.turnConsumed
  check "a read scroll leaves the pack"
    (not (any (\i => i.id == 300) outMap.game.items))
  check "reading identifies the scroll kind"
    (elem (Scroll ScrollMagicMapping) outMap.game.knownKinds)
  check "magic mapping reveals the whole level"
    (count (currentLevel outMap.game).explored == 1760)

  -- V5 magic mapping also exposes every trap on the level.
  let gMapTraps = setTraps
                    [ MkTrap (MkCoord 3 3) TrapDoor False
                    , MkTrap (MkCoord 4 3) Bear True
                    ]
                    (addToPack [scroll 308 ScrollMagicMapping] base)
      outMapTraps = step (Read 308) gMapTraps
  check "magic mapping reveals every trap"
    (all (\t => t.revealed) (currentLevel outMapTraps.game).traps)

  -- Identification scrolls identify the first matching carried item.
  let sword = weapon 301 LongSword 2 False
      gId = addToPack [sword, scroll 302 ScrollIdentifyWeapon] base
      outId = step (Read 302) gId
  check "identify weapon learns the first weapon kind"
    (elem (Weapon LongSword) outId.game.knownKinds)
  check "identify weapon announces the item"
    (hasMessageContaining "You identify the long sword" outId)

  let ringItem = ring 303 RingProtection 1 False
      wandItem = wand 304 WandLightning 4
      gIdRW = addToPack [ringItem, wandItem, scroll 305 ScrollIdentifyRingOrWand] base
      outIdRW = step (Read 305) gIdRW
  check "identify ring or wand learns the first matching kind"
    (elem (Ring RingProtection) outIdRW.game.knownKinds)

  -- Enchant weapon improves the equipped weapon.
  let sword2 = weapon 306 LongSword 0 False
      gEnch = addToPack [sword2, scroll 307 ScrollEnchantWeapon] base
      outWield = step (Wield 306) gEnch
      outEnch = step (Read 307) outWield.game
      enchItem = findPackItem outEnch.game 306
  check "enchant weapon raises exactly one weapon bonus"
    (maybe False (\i => (i.enchant == 1 && i.hitBonus == 0)
                        || (i.enchant == 0 && i.hitBonus == 1)) enchItem)
  check "enchant weapon updates the combat profile"
    (maybe False (\i => outEnch.game.player.weaponBonus == i.enchant
                         && outEnch.game.player.weaponHitBonus == i.hitBonus)
                 enchItem)

  -- Enchant armor improves the worn armor.
  let leather = armor 308 LeatherArmor 0 False
      gArm = addToPack [leather, scroll 309 ScrollEnchantArmor] base
      outWear = step (Wear 308) gArm
      outArm = step (Read 309) outWear.game
      armItem = findPackItem outArm.game 308
  check "enchant armor raises the armor enchantment"
    (maybe False (\i => i.enchant == 1) armItem)
  check "enchant armor improves AC by one"
    (outArm.game.player.armor == 7)

  -- Teleportation moves the player somewhere else.
  let outTel = step (Read 310) (addToPack [scroll 310 ScrollTeleportation] base)
  check "teleportation moves the player"
    (outTel.game.player.pos /= base.player.pos)
  check "teleportation lands on a walkable cell"
    (maybe False walkable (tileAt (currentLevel outTel.game).tiles
                              outTel.game.player.pos))
  check "teleportation reports the destination once"
    (length (filter (\m => m.key == "teleported") outTel.messages) == 1)

  -- Food detection is instant and only identifies itself when it finds food.
  let foodScroll = scroll 311 ScrollFoodDetection
      foodAt = floorItem 320 (Food FoodRation) (MkCoord 60 15) 0 False
      gFood0 = setItems [foodScroll, foodAt]
                 (addToPack [foodScroll] base)
      outFood = step (Read 311) gFood0
  check "food detection rolls no dice"
    (outFood.game.rng == gFood0.rng)
  check "food detection adds a one-action status"
    (statusTurns DetectFood outFood.game.player == 1)
  check "food detection identifies itself when food is present"
    (elem (Scroll ScrollFoodDetection) outFood.game.knownKinds)
  check "food detection leaves the food cell unexplored"
    (not (getBit 60 15 (currentLevel outFood.game).explored))

  let gNoFood0 = addToPack [scroll 321 ScrollFoodDetection]
                   (setItems [] base)
      outNoFood = step (Read 321) gNoFood0
  check "empty food detection only tingles"
    (hasMessage "Your nose tingles." outNoFood)
  check "empty food detection stays unidentified"
    (not (elem (Scroll ScrollFoodDetection) outNoFood.game.knownKinds))
  check "empty food detection adds no status"
    (not (hasStatus DetectFood outNoFood.game.player))

  -- Remove curse clears the worn armor's curse.
  let cursedArmor = armor 312 LeatherArmor 0 True
      gCurse = addToPack [cursedArmor, scroll 313 ScrollRemoveCurse] base
      wornCurse = step (Wear 312) gCurse
      outCurse = step (Read 313) wornCurse.game
  check "remove curse clears the curse"
    (maybe False (\i => not i.cursed) (findPackItem outCurse.game 312))

  -- Protect armor prevents rust damage.
  let protectedArmor = armor 314 LeatherArmor 0 False
      gProt = addToPack [protectedArmor, scroll 315 ScrollProtectArmor] base
      outWear2 = step (Wear 314) gProt
      outProt = step (Read 315) outWear2.game
      gTrap = setTraps [MkTrap (MkCoord 5 5) Rust False] outProt.game
      outRust = step (Move E) gTrap
      protItem = findPackItem outRust.game 314
  check "protect armor marks the armor"
    (maybe False (\i => i.protected) (findPackItem outProt.game 314))
  check "protected armor resists rust"
    (maybe False (\i => i.enchant == 0) protItem)
  check "protected armor announces the resistance"
    (hasMessageContaining "protected from the rust" outRust)

  let plainArmor = armor 316 LeatherArmor 0 False
      gPlain = addToPack [plainArmor] base
      outWear3 = step (Wear 316) gPlain
      gRust = setTraps [MkTrap (MkCoord 5 5) Rust False] outWear3.game
      outPlain = step (Move E) gRust
      plainItem = findPackItem outPlain.game 316
  check "unprotected armor rusts"
    (maybe False (\i => i.enchant == -1) plainItem)

  -- Create monster adds a monster.
  let outCreate = step (Read 317)
                    (addToPack [scroll 317 ScrollCreateMonster] base)
      created = case (currentLevel outCreate.game).monsters of
                  [m] => Just m
                  _ => Nothing
  check "create monster adds a monster"
    (length (currentLevel outCreate.game).monsters == 1)
  check "create monster places the monster next to the player"
    (maybe False (\m => chebyshev m.pos base.player.pos == 1) created)

  let blockers =
        [ MkMonster 11 Emu (MkCoord 3 4) 4 4 Asleep []
        , MkMonster 12 Emu (MkCoord 4 4) 4 4 Asleep []
        , MkMonster 13 Emu (MkCoord 5 4) 4 4 Asleep []
        , MkMonster 14 Emu (MkCoord 3 5) 4 4 Asleep []
        , MkMonster 15 Emu (MkCoord 5 5) 4 4 Asleep []
        , MkMonster 16 Emu (MkCoord 3 6) 4 4 Asleep []
        , MkMonster 17 Emu (MkCoord 4 6) 4 4 Asleep []
        , MkMonster 18 Emu (MkCoord 5 6) 4 4 Asleep []
        ]
      gFull = setMonsters blockers
                (addToPack [scroll 322 ScrollCreateMonster] base)
      outFull = step (Read 322) gFull
  check "create monster with no free neighbour cries faintly"
    (hasMessage "You hear a faint cry of anguish in the distance." outFull)
  check "a failed create monster adds no monster"
    (length (currentLevel outFull.game).monsters == 8)

  -- Reading a scare-monster scroll only laughs; the scroll works when it
  -- is left on the floor.
  let rat = MkMonster 1 Emu (MkCoord 6 5) 4 4 Chasing []
      gScare = setMonster rat (addToPack [scroll 318 ScrollScareMonster] base)
      outScare = step (Read 318) gScare
      scareM = monsterById 1 outScare.game
  check "reading a scare monster scroll only laughs"
    (hasMessage "You hear maniacal laughter in the distance." outScare)
  check "reading a scare monster scroll does not scare monsters"
    (maybe False (\m => m.state == Chasing && not (monsterHas Scared m)) scareM)

  let scareOnPath = floorItem 700 (Scroll ScrollScareMonster)
                               (MkCoord 5 5) 0 False
      gBlocked = setItems [scareOnPath] (setMonster rat base)
      outBlocked = step Wait gBlocked
  check "a floor scare scroll keeps a monster off its cell"
    (maybe False (\m => m.pos /= MkCoord 5 5)
       (monsterById 1 outBlocked.game))

  let plainOnPath = floorItem 701 (Scroll ScrollMagicMapping)
                               (MkCoord 5 5) 0 False
      gPlainPath = setItems [plainOnPath] (setMonster rat base)
      outPlainPath = step Wait gPlainPath
  check "an ordinary floor scroll does not block a monster"
    (maybe False (\m => m.pos == MkCoord 5 5)
       (monsterById 1 outPlainPath.game))

  check "create monster skips a cell with a scare scroll"
    (not (elem (MkCoord 5 5)
            (createMonsterCells (setItems [scareOnPath] base))))
  check "create monster may use a cell with an ordinary scroll"
    (elem (MkCoord 5 5)
       (createMonsterCells (setItems [plainOnPath] base)))

  let gHold = setMonster rat (addToPack [scroll 319 ScrollHoldMonster] base)
      outHold = step (Read 319) gHold
      holdM = monsterById 1 outHold.game
  check "hold monster stops monsters"
    (maybe False (\m => monsterHas Held m) holdM)
  check "a held monster does not move"
    (maybe False (\m => m.pos == MkCoord 6 5) holdM)

  let farRat = MkMonster 2 Emu (MkCoord 9 5) 4 4 Chasing []
      gHoldFar = setMonster farRat
                   (addToPack [scroll 323 ScrollHoldMonster] base)
      outHoldFar = step (Read 323) gHoldFar
  check "hold monster leaves distant monsters free"
    (maybe False (\m => not (monsterHas Held m))
                   (monsterById 2 outHoldFar.game))

  let gSleep = setMonster rat (addToPack [scroll 320 ScrollSleep] base)
      outSleep = step (Read 320) gSleep
  check "the sleep scroll puts the reader to sleep"
    (hasStatus Sleeping outSleep.game.player
     && hasMessage "You fall asleep." outSleep)
  check "the sleep scroll leaves monsters awake"
    (maybe False (\m => not (monsterHas Sleeping m))
                   (monsterById 1 outSleep.game))

  let gAgg = setMonster ({ state := Asleep
                         , statuses := [MkStatus Sleeping 20] } rat)
               (addToPack [scroll 321 ScrollAggravateMonsters] base)
      outAgg = step (Read 321) gAgg
  check "aggravate monsters wakes and chases"
    (maybe False (\m => m.state == Chasing && not (monsterHas Sleeping m))
                   (monsterById 1 outAgg.game))

  let gConf = setMonster rat (addToPack [scroll 322 ScrollConfuseMonster] base)
      outConf = step (Read 322) gConf
  check "confuse monster arms the next hit"
    (hasStatus ConfuseNext outConf.game.player)
  let adjacentRat = MkMonster 1 Emu (MkCoord 5 5) 4 4 Chasing []
      sureHit = setPlayerStats (\p => { level := 100 } p) outConf.game
      outConfHit = step (Move E) (setMonster adjacentRat sureHit)
  check "the next hit confuses the monster"
    (maybe False (monsterHas Confused) (monsterById 1 outConfHit.game))
  check "the confuse-next status is consumed"
    (not (hasStatus ConfuseNext outConfHit.game.player))

potionDetectionTests : IO ()
potionDetectionTests = do
  let detection = potion 609 PotionMagicDetection
      gItems = setItems
        (detection ::
        [ floorItem 600 (Potion PotionHealing) (MkCoord 60 15) 0 False
        , floorItem 601 (Scroll ScrollTeleportation) (MkCoord 61 15) 0 False
        , floorItem 602 (Ring RingProtection) (MkCoord 62 15) 0 False
        , floorItem 603 (Wand WandLight) (MkCoord 63 15) 0 False
        , floorItem 604 (Weapon Dagger) (MkCoord 64 15) 0 False
        , floorItem 605 (Weapon Dagger) (MkCoord 65 15) 1 False
        , floorItem 606 (Armor LeatherArmor) (MkCoord 66 15) (-1) False
        , floorItem 607 (Food FoodRation) (MkCoord 67 15) 0 False
        , floorItem 608 Gold (MkCoord 68 15) 0 False
        , floorItem 610 Amulet (MkCoord 69 15) 0 False
        ])
        (addToPack [detection] base)
      cleared = updateCurrentLevel (\l => { explored := empty } l) gItems
      outMagic = step (Quaff 609) cleared
      ex = currentLevel outMagic.game
  check "magic detection leaves detected cells unexplored"
    (not (any (\x => getBit x 15 ex.explored)
              [60, 61, 62, 63, 65, 66, 69]))
  check "magic detection adds a one-action status"
    (statusTurns DetectMagic outMagic.game.player == 1)
  check "magic detection identifies itself when it finds magic"
    (elem (Potion PotionMagicDetection) outMagic.game.knownKinds)

  let noMagic = setItems [detection] (addToPack [detection] base)
      outNoMagic = step (Quaff 609)
                     (updateCurrentLevel (\l => { explored := empty } l)
                       noMagic)
  check "empty magic detection gives a normal feeling"
    (hasMessage
      "You have a normal feeling for a moment, then it passes."
      outNoMagic)
  check "empty magic detection stays unidentified"
    (not (elem (Potion PotionMagicDetection) outNoMagic.game.knownKinds)
     && not (hasStatus DetectMagic outNoMagic.game.player))

  let outNoMagicTrip = step (Quaff 609)
                         (withStatus Hallucinating 10
                           (updateCurrentLevel
                             (\l => { explored := empty } l)
                             noMagic))
  check "empty magic detection feels strange while hallucinating"
    (hasMessage
      "You have a strange feeling for a moment, then it passes."
      outNoMagicTrip)

  let carrier = MkMonster 30 Orc (MkCoord 60 15) 10 10 Asleep []
      carried = MkItem 612 (Potion PotionHealing) (CarriedBy 30)
                        1 0 False 0 False 0
      gCarried0 = setMonster carrier (addToPack [detection] base)
      gCarried : Game
      gCarried = { items := carried :: gCarried0.items } gCarried0
      outCarried = step (Quaff 609) gCarried
  check "magic detection finds magic carried by a monster"
    (elem (Potion PotionMagicDetection) outCarried.game.knownKinds
     && hasStatus DetectMagic outCarried.game.player)
  check "magic detection does not roll dice"
    (outCarried.game.rng == gCarried.rng)

  let monsterPotion = potion 611 PotionDetectMonsters
      gNoMonsters = setItems [monsterPotion]
                      (addToPack [monsterPotion] base)
      outNoMonsters = step (Quaff 611) gNoMonsters
  check "empty monster detection gives a normal feeling"
    (hasMessage
      "You have a normal feeling for a moment, then it passes."
      outNoMonsters)
  check "empty monster detection stays unidentified"
    (not (elem (Potion PotionDetectMonsters) outNoMonsters.game.knownKinds)
     && not (hasStatus DetectMonsters outNoMonsters.game.player))

  let rat = MkMonster 1 Emu (MkCoord 70 15) 4 4 Asleep []
      gWithMonster = setMonster rat
                       (setItems [monsterPotion]
                         (addToPack [monsterPotion] base))
      outMonsters = step (Quaff 611) gWithMonster
  check "monster detection identifies itself when monsters are present"
    (hasMessage "You sense the presence of monsters." outMonsters
     && elem (Potion PotionDetectMonsters) outMonsters.game.knownKinds)
  check "monster detection does not roll dice"
    (outMonsters.game.rng == gWithMonster.rng)
  check "monster detection lasts twenty turns"
    (case find (\s => s.statusKind == DetectMonsters)
               outMonsters.game.player.statuses of
       Just s => s.remaining == 19
       Nothing => False)

  let farPhantom = MkMonster 2 Phantom (MkCoord 70 15) 10 10 Asleep []
      hiddenPotion = potion 612 PotionDetectMonsters
      gHidden = setMonster farPhantom
                  (setItems [hiddenPotion]
                    (addToPack [hiddenPotion] base))
      outHidden = step (Quaff 612) gHidden
  check "a concealed monster does not identify monster detection"
    (hasMessage
      "You have a normal feeling for a moment, then it passes."
      outHidden
     && not (elem (Potion PotionDetectMonsters) outHidden.game.knownKinds)
     && not (hasStatus DetectMonsters outHidden.game.player))

  let nearPhantom = MkMonster 3 Phantom (MkCoord 5 5) 10 10 Asleep []
      nearPotion = potion 613 PotionDetectMonsters
      gNear = setMonster nearPhantom
                (setItems [nearPotion] (addToPack [nearPotion] base))
      outNear = step (Quaff 613) gNear
  check "an adjacent invisible monster identifies monster detection"
    (hasMessage "You sense the presence of monsters." outNear
     && elem (Potion PotionDetectMonsters) outNear.game.knownKinds)

wandTests : IO ()
wandTests = do
  let bigRat = MkMonster 1 Emu (MkCoord 6 5) 100 100 Awake []

  let gLight = addToPack [wand 400 WandLight 5] base
      outLight = step (Zap 400 E) gLight
  check "zapping consumes a turn" outLight.turnConsumed
  check "zapping consumes one charge"
    (maybe False (\i => i.charges == 4) (findPackItem outLight.game 400))
  check "zapping identifies the wand kind"
    (elem (Wand WandLight) outLight.game.knownKinds)
  check "the light wand reveals only the current room"
    (count (currentLevel outLight.game).explored == 220
     && not (getBit 35 5 (currentLevel outLight.game).explored))

  let damageWand : WandKind -> ItemId -> String -> IO ()
      damageWand k iid label = do
        let g = { rng := fromSeed (failedMagicSaveSeed Emu 0) }
                  (setMonster bigRat (addToPack [wand iid k 5] base))
            out = step (Zap iid E) g
        check label
          (case monsterById 1 out.game of
             Just m => m.hp < 100
             Nothing => True)

  damageWand WandLightning 401 "lightning damages a monster"
  damageWand WandFire 402 "fire damages a monster"
  damageWand WandCold 403 "cold damages a monster"
  damageWand WandMagicMissile 404 "magic missile damages a monster"

  let dragonTarget = MkMonster 1 Dragon (MkCoord 6 5) 100 100 Awake []
      gReflect = { rng := fromSeed (failedMagicSaveSeed Dragon 0) }
                   (setMonster dragonTarget
                     (addToPack [wand 414 WandFire 5] base))
      outReflect = step (Zap 414 E) gReflect
  check "fire bounces off a dragon"
    (hasMessage "The flame bounces off the dragon." outReflect)
  check "a reflected flame does not damage the dragon"
    (case monsterById 1 outReflect.game of
       Just m => m.hp == 100
       Nothing => False)

  let gDragonSave = { rng := fromSeed (successfulMagicSaveSeed Dragon 0) }
                      (setMonster dragonTarget
                        (addToPack [wand 415 WandFire 5] base))
      outDragonSave = step (Zap 415 E) gDragonSave
  check "a dragon that saves lets the flame pass"
    (hasMessage "The flame whizzes past the dragon." outDragonSave)
  check "a saved flame does not damage the dragon"
    (case monsterById 1 outDragonSave.game of
       Just m => m.hp == 100
       Nothing => False)

  let gSavedBolt = { rng := fromSeed (successfulMagicSaveSeed Emu 0) }
                     (setMonster bigRat
                       (addToPack [wand 416 WandLightning 5] base))
      outSavedBolt = step (Zap 416 E) gSavedBolt
  check "a monster that saves takes no lightning damage"
    (hasMessage "The bolt whizzes past the emu." outSavedBolt
     && maybe False (\m => m.hp == 100) (monsterById 1 outSavedBolt.game))
  check "a saved beam leaves the monster chasing"
    (maybe False (\m => m.state == Chasing) (monsterById 1 outSavedBolt.game))
  check "a saved beam consumes exactly one saving throw"
    (sameState outSavedBolt.game.rng
      (snd (monsterMagicSave bigRat
             (fromSeed (successfulMagicSaveSeed Emu 0)))))

  let gSavedMissile = { rng := fromSeed (successfulMagicSaveSeed Emu 0) }
                        (setMonster bigRat
                          (addToPack [wand 417 WandMagicMissile 5] base))
      outSavedMissile = step (Zap 417 E) gSavedMissile
  check "a saved magic missile vanishes"
    (hasMessage "The missile vanishes with a puff of smoke." outSavedMissile)
  check "a saved magic missile does not damage the monster"
    (maybe False (\m => m.hp == 100) (monsterById 1 outSavedMissile.game))

  let pair : List Monster
      pair = [ beamTestMonster Dragon
             , MkMonster 2 Emu (MkCoord 8 5) 100 100 Awake [] ]
      gPierce : Game
      gPierce = { rng := fromSeed (piercingBeamSeed 0) }
                  (setMonsters pair
                    (addToPack [wand 418 WandLightning 5] base))
      outPierce = step (Zap 418 E) gPierce
  check "a saved bolt passes through to the next monster"
    (hasMessage "The bolt whizzes past the dragon." outPierce
     && (case monsterById 2 outPierce.game of
           Just m => m.hp < 100
           Nothing => False))
  check "a passed-through bolt leaves the first monster unharmed"
    (maybe False (\m => m.hp == 100) (monsterById 1 outPierce.game))

  let gNoPierce : Game
      gNoPierce = { rng := fromSeed (piercingBeamSeed 0) }
                    (setMonsters pair
                      (addToPack [wand 419 WandMagicMissile 5] base))
      outNoPierce = step (Zap 419 E) gNoPierce
  check "a saved magic missile does not pass through"
    (case monsterById 2 outNoPierce.game of
       Just m => m.hp == 100
       Nothing => False)

  let gStop : Game
      gStop = { rng := fromSeed (failedMagicSaveSeed Dragon 0) }
                (setMonsters pair
                  (addToPack [wand 420 WandLightning 5] base))
      outStop = step (Zap 420 E) gStop
  check "a failed save stops the bolt at the first monster"
    ((case monsterById 1 outStop.game of
        Just m => m.hp < 100
        Nothing => True)
     && (case monsterById 2 outStop.game of
           Just m => m.hp == 100
           Nothing => False))

  let outInvis = step (Zap 405 E)
                   (addToPack [wand 405 WandInvisibility 5] base)
  check "invisibility grants the status"
    (hasStatus Invisible outInvis.game.player)

  let outHaste = step (Zap 406 E)
                   (setMonster bigRat
                     (addToPack [wand 406 WandHasteMonster 5] base))
  check "haste monster applies hasted"
    (maybe False (monsterHas Hasted) (monsterById 1 outHaste.game))

  let outSlow = step (Zap 407 E)
                  (setMonster bigRat
                    (addToPack [wand 407 WandSlowMonster 5] base))
  check "slow monster applies slowed"
    (maybe False (monsterHas Slowed) (monsterById 1 outSlow.game))

  let gDrain = setPlayerStats (\p => { hp := 5 } p)
                 (setMonster bigRat (addToPack [wand 408 WandDrainLife 5] base))
      outDrain = step (Zap 408 E) gDrain
  check "drain life halves the player's HP"
    (outDrain.game.player.hp == 2)
  check "drain life damages the monster by the drained half"
    (case monsterById 1 outDrain.game of
       Just m => m.hp == 98
       Nothing => False)

  let twoTargets = [ MkMonster 1 Emu (MkCoord 6 5) 100 100 Awake []
                   , MkMonster 2 Orc (MkCoord 7 5) 100 100 Awake []
                   ]
      gDrainMany = setPlayerStats (\p => { hp := 10 } p)
                     (setMonsters twoTargets
                       (addToPack [wand 413 WandDrainLife 5] base))
      outDrainMany = step (Zap 413 E) gDrainMany
  check "drain life spreads the drained half among the room"
    (outDrainMany.game.player.hp == 5
     && maybe False (\m => m.hp == 98) (monsterById 1 outDrainMany.game)
     && maybe False (\m => m.hp == 98) (monsterById 2 outDrainMany.game))

  let gTooWeak = setPlayerStats (\p => { hp := 1 } p)
                   (addToPack [wand 411 WandDrainLife 3] base)
      outTooWeak = step (Zap 411 E) gTooWeak
  check "drain life refuses a player below two HP"
    (hasMessage "You are too weak to use it." outTooWeak)
  check "a refused drain life keeps its charge"
    (case findPackItem outTooWeak.game 411 of
       Just i => i.charges == 3
       Nothing => False)

  let gTingle = setPlayerStats (\p => { hp := 10 } p)
                  (addToPack [wand 412 WandDrainLife 3] base)
      outTingle = step (Zap 412 E) gTingle
  check "drain life with no monsters only tingles"
    (hasMessage "You have a tingling feeling." outTingle
     && outTingle.game.player.hp == 10)

  let outNothing = step (Zap 409 E)
                     (addToPack [wand 409 WandNothing 5] base)
  check "wand of nothing does nothing"
    (hasMessage "Nothing happens." outNothing)

  let outEmpty = step (Zap 410 E)
                   (addToPack [wand 410 WandNothing 0] base)
  check "an empty wand sputters"
    (hasMessage "The wand sputters." outEmpty)
  check "an empty wand is not consumed or identified"
    (not outEmpty.turnConsumed
     && not (elem (Wand WandNothing) outEmpty.game.knownKinds))

  let outAway = step (Zap 411 E)
                  (setMonster bigRat
                    (addToPack [wand 411 WandTeleportAway 5] base))
  check "teleport away moves the monster"
    (maybe True (\m => m.pos /= MkCoord 6 5) (monsterById 1 outAway.game))

  let outTo = step (Zap 412 E)
                (addToPack [wand 412 WandTeleportTo 5] base)
  check "teleport to moves the player"
    (outTo.game.player.pos /= base.player.pos)
  check "teleport to reports the destination once"
    (length (filter (\m => m.key == "teleported") outTo.messages) == 1)

  let cancelled = { statuses := [MkStatus Held 5], state := Fleeing } bigRat
      outCancel = step (Zap 413 E)
                    (setMonster cancelled
                      (addToPack [wand 413 WandCancellation 5] base))
  check "cancellation marks the monster"
    (case monsterById 1 outCancel.game of
       Just m => isCancelled m && not (isMimicking m)
       Nothing => False)
  check "cancellation keeps other statuses and the monster state"
    (case monsterById 1 outCancel.game of
       Just m => m.state == Fleeing
                 && any (\s => s.statusKind == Held) m.statuses
       Nothing => False)

  let mimic = MkMonster 2 Xeroc (MkCoord 6 5) 10 10 Asleep
                       [MkStatus Mimicking 1]
      outMimicCancel = step (Zap 415 E)
                         (setMonster mimic
                           (addToPack [wand 415 WandCancellation 5] base))
  check "cancellation drops a xeroc disguise"
    (case monsterById 2 outMimicCancel.game of
       Just m => isCancelled m && not (isMimicking m)
       Nothing => False)

ringTests : IO ()
ringTests = do
  let protection = ring 500 RingProtection 2 False
      strength = ring 501 RingAddStrength 1 False
      extra = ring 502 RingIncreaseDamage 0 False
      gRings = addToPack [protection, strength, extra] base
      outFirst = step (PutOnRing 500) gRings
  check "putting on a ring consumes a turn" outFirst.turnConsumed
  check "the first ring goes on the left hand"
    (outFirst.game.player.leftRing == Just 500)
  check "a +2 protection ring adds two points of ring AC"
    (outFirst.game.player.ringArmor == 2)
  check "ring AC feeds the armor class"
    (playerArmorClass outFirst.game.player
     == outFirst.game.player.armor - 2)

  let outSecond = step (PutOnRing 501) outFirst.game
  check "the second ring goes on the right hand"
    (outSecond.game.player.rightRing == Just 501)
  check "an add-strength ring raises effective strength"
    (outSecond.game.player.ringStrength == 1
     && effectiveStrength outSecond.game.player == 17)

  let outThird = step (PutOnRing 502) outSecond.game
  check "a third ring is refused"
    (hasMessageContaining "fingers are already full" outThird)
  check "a refused ring does not consume a turn"
    (not outThird.turnConsumed)

  let outOff = step (TakeOff 500) outSecond.game
  check "taking off a ring clears its bonus"
    (outOff.game.player.leftRing == Nothing
     && outOff.game.player.ringArmor == 0)

  let cursedRing = ring 503 RingProtection 0 True
      gCursed = addToPack [cursedRing] base
      outCursed = step (PutOnRing 503) gCursed
      outRemove = step (TakeOff 503) outCursed.game
  check "a cursed ring cannot be removed"
    (hasMessageContaining "cursed ring" outRemove
     && outRemove.game.player.leftRing == Just 503)

  let seeRing = ring 504 RingSeeInvisible 0 False
      outSee = step (PutOnRing 504) (addToPack [seeRing] base)
  check "a see-invisible ring grants sight"
    (playerSeesInvisible outSee.game)

  let dexRing = ring 513 RingDexterity 2 False
      outDex = step (PutOnRing 513) (addToPack [dexRing] base)
  check "a dexterity ring improves accuracy but not AC"
    (outDex.game.player.ringAccuracy == 2
     && outDex.game.player.ringArmor == 0)

  let aggroRing = ring 505 RingAggravateMonster 0 False
      asleepRat = MkMonster 1 Emu (MkCoord 8 5) 4 4 Asleep [MkStatus Sleeping 20]
      outAggro = step (PutOnRing 505)
                   (setMonster asleepRat (addToPack [aggroRing] base))
  check "an aggravate ring wakes monsters"
    (maybe False (\m => m.state == Chasing && not (monsterHas Sleeping m))
                   (monsterById 1 outAggro.game))

  let stairsRing = ring 514 RingAggravateMonster 0 False
      onStairs = setPlayerStats
                   (\p => { leftRing := Just 514 }
                            ({ pos := MkCoord 47 8 } p))
                   (addToPack [stairsRing] base)
      descended = step Descend onStairs
      newFloorMonsters = (currentLevel descended.game).monsters
  check "an aggravate ring starts a new floor's monsters running"
    (not (null newFloorMonsters)
     && all (\m => m.state == Chasing) newFloorMonsters)

  let regenRing = ring 506 RingRegeneration 0 False
      gRegen = setPlayerStats (\p => { hp := 5 } p)
                 (addToPack [regenRing] base)
      outRegen0 = step (PutOnRing 506) gRegen
      outRegen1 = step Wait outRegen0.game
      outRegen2 = step Wait outRegen1.game
      outRegen3 = step Wait outRegen2.game
  check "regeneration heals one HP per turn"
    (outRegen1.game.player.hp == 7 && outRegen3.game.player.hp == 9)

  let slowRing = ring 507 RingSlowDigestion 0 False
      outSlow0 = step (PutOnRing 507) (addToPack [slowRing] base)
      outSlow1 = step Wait outSlow0.game
      outSlow2 = step Wait outSlow1.game
  check "slow digestion halves hunger drain"
    (outSlow2.game.player.hunger == 1298)

  let slowRing2 = ring 508 RingSlowDigestion 0 False
      gSlow2 = addToPack [slowRing2] outSlow0.game
      outSlow3 = step (PutOnRing 508) gSlow2
      outSlow4 = step Wait outSlow3.game
  check "two slow-digestion rings stop hunger"
    (outSlow4.game.player.hunger == 1299)

  let slowRingA = ring 515 RingSlowDigestion 0 False
      slowRingB = ring 516 RingSlowDigestion 0 False
      gSlowFull0 = addToPack [slowRingA, slowRingB] base
      gSlowFull1 = step (PutOnRing 515) gSlowFull0
      gSlowFull2 = step (PutOnRing 516) gSlowFull1.game
      gFullTwo = setPlayerStats (\p => { hunger := stomachSize } p)
                   gSlowFull2.game
      outFullTwo = step Wait gFullTwo
  check "two slow-digestion rings keep a full stomach full"
    (outFullTwo.game.player.hunger == stomachSize)

  let gFullOne = setPlayerStats (\p => { hunger := stomachSize } p)
                   gSlowFull1.game
      outFullOneA = step Wait gFullOne
      outFullOneB = step Wait outFullOneA.game
  check "one slow-digestion ring keeps a full stomach nearly full"
    (outFullOneB.game.player.hunger >= stomachSize - 1)

  let maintainRing = ring 509 RingMaintainArmor 0 False
      leather = armor 510 LeatherArmor 0 False
      gMaint = addToPack [maintainRing, leather] base
      outMaint0 = step (PutOnRing 509) gMaint
      outMaint1 = step (Wear 510) outMaint0.game
      gRust = setTraps [MkTrap (MkCoord 5 5) Rust False] outMaint1.game
      outMaint = step (Move E) gRust
      maintItem = findPackItem outMaint.game 510
  check "maintain armor protects worn armor"
    (maybe False (\i => i.enchant == 0) maintItem)

  let stealthRing = ring 511 RingStealth 0 False
      farRat = MkMonster 1 Emu (MkCoord 14 5) 4 4 Asleep []
      gNoStealth = { rng := fromSeed 1 } (setMonster farRat base)
      outNoStealth = step Wait gNoStealth
      gStealth = step (PutOnRing 511) (setMonster farRat
                    (addToPack [stealthRing] base))
      outStealth = step Wait ({ rng := fromSeed 1 } gStealth.game)
  check "a distant monster wakes without stealth"
    (maybe False (\m => m.state == Chasing) (monsterById 1 outNoStealth.game))
  check "a stealth ring stops the mean wake"
    (maybe False (\m => m.state == Asleep) (monsterById 1 outStealth.game))

  let teleRing = ring 512 RingTeleportation 0 False
      gTele = addToPack [teleRing] base
      outTele0 = step (PutOnRing 512) gTele
  check "a teleportation ring is equipped"
    (outTele0.game.player.leftRing == Just 512)
  let teleportLoop : Nat -> Game -> Game
      teleportLoop Z g = g
      teleportLoop (S k) g =
        let g' = (step Wait g).game
        in if g'.player.pos /= base.player.pos then g' else teleportLoop k g'
      teleported = teleportLoop 500 outTele0.game
  check "a teleportation ring eventually moves the player"
    (teleported.player.pos /= base.player.pos)

isFloorItem : Item -> Bool
isFloorItem i = case i.location of
                  OnFloor _ _ => True
                  InPack => False
                  CarriedBy _ => False

||| A player who always hits (level 100) or always misses (level -50)
||| with a thrown weapon.
sureShot : Game -> Game
sureShot g = { player.level := 100 } g

wildShot : Game -> Game
wildShot g = { player.level := -50 } g

throwTests : IO ()
throwTests = do
  let bigRat = MkMonster 1 Emu (MkCoord 6 5) 100 100 Awake []
      dagger = weapon 600 Dagger 0 False
      gThrow = sureShot (setMonster bigRat (addToPack [dagger] base))
      outThrow = step (Throw 600 E) gThrow
  check "throwing consumes a turn" outThrow.turnConsumed
  check "a thrown weapon damages the target"
    (case monsterById 1 outThrow.game of
       Just m => m.hp < 100
       Nothing => True)
  let arrowItem = weapon 604 Arrow 0 False
      gArrow = sureShot (setMonster bigRat (addToPack [arrowItem] base))
      outArrow = step (Throw 604 E) gArrow
  check "an arrow thrown by hand does its 1d1 melee damage"
    (case monsterById 1 outArrow.game of
       Just m => m.hp == 98
       Nothing => False)
  let bow = weapon 606 ShortBow 1 False
      gBow = { player.wielded := Just 606 }
               (sureShot (setMonster bigRat (addToPack [bow, arrowItem] base)))
      outBow = step (Throw 604 E) gBow
  check "an arrow shot from a wielded bow rolls 2d3 plus the bow's bonus"
    (case monsterById 1 outBow.game of
       Just m => m.hp <= 96 && m.hp >= 91
       Nothing => False)
  check "a thrown weapon leaves the pack"
    (not (any (\i => i.id == 600 && i.location == InPack) outThrow.game.items))
  check "a thrown weapon that hits is spent"
    (not (any (\i => i.id == 600) outThrow.game.items))
  let outMiss = step (Throw 600 E)
                  (wildShot (setMonster bigRat (addToPack [dagger] base)))
  check "a thrown weapon that misses lands before the target"
    (any (\i => i.id == 600 && i.location == OnFloor 1 (MkCoord 5 5))
         outMiss.game.items)
  check "a miss says the weapon missed"
    (hasMessageContaining "misses the emu" outMiss)
  check "a miss leaves the target unhurt"
    (maybe False (\m => m.hp == 100) (monsterById 1 outMiss.game))

  let quiver = { count := 20 } (weapon 607 Arrow 0 False)
      gQuiver = wildShot (setMonster bigRat (addToPack [quiver] base))
      outQuiver = step (Throw 607 E) gQuiver
  check "throwing from a stack throws one arrow"
    (any (\i => i.id == 607 && i.location == InPack && i.count == 19)
         outQuiver.game.items)
  check "the thrown arrow is a new single item"
    (any (\i => i.id == gQuiver.nextItemId && i.count == 1 && isFloorItem i)
         outQuiver.game.items
     && outQuiver.game.nextItemId == gQuiver.nextItemId + 1)
  check "the stack keeps its pack slot"
    (outQuiver.game.player.inventory == gQuiver.player.inventory)

  let pile = { count := 9, location := OnFloor 1 base.player.pos }
               (weapon 608 Arrow 0 False)
      gPile = { items $= (++ [pile]) } (addToPack [quiver] base)
      outPile = step PickUp gPile
  check "picked-up arrows join the matching stack"
    (any (\i => i.id == 607 && i.count == 29) outPile.game.items
     && not (any (\i => i.id == 608) outPile.game.items)
     && length outPile.game.player.inventory
          == length gPile.player.inventory)
  let oddPile = { enchant := 1, hitBonus := 1 } pile
      outOdd = step PickUp ({ items $= (++ [oddPile]) } (addToPack [quiver] base))
  check "arrows of another make take their own slot"
    (any (\i => i.id == 608 && i.location == InPack) outOdd.game.items
     && any (\i => i.id == 607 && i.count == 20) outOdd.game.items)

  let potionItem = potion 601 PotionHealing
      gPotion = setMonster bigRat (addToPack [potionItem] base)
      outPotion = step (Throw 601 E) gPotion
  check "a thrown potion damages the target"
    (case monsterById 1 outPotion.game of
       Just m => m.hp < 100
       Nothing => True)
  check "a thrown potion shatters and disappears"
    (not (any (\i => i.id == 601) outPotion.game.items))

  let emptyPotion = potion 605 PotionHealing
      outEmptyPotion = step (Throw 605 E) (addToPack [emptyPotion] base)
  check "a potion thrown at empty space lands intact"
    (any (\i => i.id == 605 && isFloorItem i) outEmptyPotion.game.items
     && not (any (\i => i.id == 605 && i.location == InPack)
              outEmptyPotion.game.items))
  check "a potion thrown at empty space does not shatter"
    (not (hasMessageContaining "shatters" outEmptyPotion))

  let equipped = weapon 602 Dagger 0 False
      gEquipped = addToPack [equipped] base
      outWield = step (Wield 602) gEquipped
      outEquippedThrow = step (Throw 602 E) outWield.game
  check "an equipped item cannot be thrown"
    (hasMessageContaining "Take it off" outEquippedThrow)
  check "a refused throw does not consume a turn"
    (not outEquippedThrow.turnConsumed)

  let floorDagger = weapon 603 Dagger 0 False
      outFloor = step (Throw 603 E) (addToPack [floorDagger] base)
  check "throwing at empty space lands on the floor"
    (any (\i => i.id == 603 && isFloorItem i) outFloor.game.items)

monsterStatusTests : IO ()
monsterStatusTests = do
  let ratAt : Coord -> MonsterState -> List Status -> Monster
      ratAt c s ss = MkMonster 1 Emu c 4 4 s ss

  let held = ratAt (MkCoord 6 5) Chasing [MkStatus Held 5]
      outHeld = step Wait (setMonster held base)
  check "a held monster stays put"
    (maybe False (\m => m.pos == MkCoord 6 5) (monsterById 1 outHeld.game))
  check "the held status is still active"
    (maybe False (monsterHas Held) (monsterById 1 outHeld.game))

  let longHeld = ratAt (MkCoord 6 5) Chasing [MkStatus Held 1]
      outLongHeld = foldl (\gg, _ => (step Wait gg).game)
                      (setMonster longHeld base) [1, 2, 3, 4, 5]
  check "a held monster stays held past the old timer"
    (maybe False (\m => m.pos == MkCoord 6 5 && monsterHas Held m)
       (monsterById 1 outLongHeld))

  let gAggHeld = setMonster longHeld
                   (addToPack [scroll 324 ScrollAggravateMonsters] base)
      outAggHeld = step (Read 324) gAggHeld
  check "aggravate releases a held monster"
    (maybe False (\m => m.state == Chasing && not (monsterHas Held m))
       (monsterById 1 outAggHeld.game))

  let confused = ratAt (MkCoord 6 5) Chasing [MkStatus Confused 10]
      outConfused = step Wait (setMonster confused base)
  check "a confused monster moves randomly"
    (maybe False (\m => m.pos /= MkCoord 6 5)
       (monsterById 1 outConfused.game))

  let scared = ratAt (MkCoord 8 5) Chasing [MkStatus Scared 10]
      outScared = step Wait (setMonster scared base)
  check "a scared monster flees"
    (maybe False (\m => m.pos /= MkCoord 8 5
                        && chebyshev m.pos base.player.pos >= 4)
       (monsterById 1 outScared.game))

  let hasted = ratAt (MkCoord 8 5) Chasing [MkStatus Hasted 10]
      outHasted = step Wait (setMonster hasted base)
  check "a hasted monster acts twice"
    (maybe False (\m => chebyshev m.pos base.player.pos == 2)
       (monsterById 1 outHasted.game))

  let slowed = ratAt (MkCoord 8 5) Chasing [MkStatus Slowed 10]
      outSlowed = step Wait (setMonster slowed base)
  check "a slowed monster skips its action"
    (maybe False (\m => m.pos == MkCoord 8 5) (monsterById 1 outSlowed.game))

  let paralyzed = ratAt (MkCoord 8 5) Chasing [MkStatus Paralyzed 10]
      outParalyzed = step Wait (setMonster paralyzed base)
  check "a paralyzed monster skips its action"
    (maybe False (\m => m.pos == MkCoord 8 5)
       (monsterById 1 outParalyzed.game))

  let gInvisible = withStatus Invisible 10
                     (setMonster (ratAt (MkCoord 8 5) Chasing []) base)
      outInvisible = step Wait gInvisible
  check "an invisible player is not chased at range"
    (maybe False (\m => m.pos == MkCoord 8 5)
       (monsterById 1 outInvisible.game))

  let shortConfused = ratAt (MkCoord 8 5) Chasing [MkStatus Confused 1]
      outExpired = step Wait (setMonster shortConfused base)
  check "monster statuses expire"
    (maybe False (\m => not (monsterHas Confused m))
       (monsterById 1 outExpired.game))

vulnerablePlayer : Game -> Game
vulnerablePlayer =
  setPlayerStats (\p => { armor := 100, hp := 100, maxHp := 100 } p)

monsterAbilityTests : IO ()
monsterAbilityTests = do
  let adjacent : MonsterId -> MonsterKind -> Int32 -> Monster
      adjacent i k hp = MkMonster i k (MkCoord 5 5) hp hp Chasing []

  let outPoison = step Wait
        (vulnerablePlayer
          (setMonster (adjacent 10 Rattlesnake 20) base))
  check "a rattlesnake drains strength on a hit"
    (outPoison.game.player.strength < 16)

  check "a medusa has three attacks"
    (length (monsterSpec Medusa).attacks == 3)

  let outHold = step Wait
        (vulnerablePlayer
          (setMonster (adjacent 12 VenusFlytrap 20) base))
  check "a venus flytrap holds on a hit"
    (outHold.game.flytrapHold
     && not (hasStatus Held outHold.game.player))

  let outDrain = step Wait
        (vulnerablePlayer
          (setMonster (adjacent 13 Vampire 20) base))
  check "a vampire drains 1d5 maximum HP"
    (outDrain.game.player.maxHp < 100 && outDrain.game.player.maxHp >= 95)

  let gWraith = setPlayerStats (\p => { exp := 20 } p)
                  (vulnerablePlayer
                    (setMonster (adjacent 14 Wraith 20) base))
      outWraith = step Wait gWraith
  check "a wraith drains experience"
    (outWraith.game.player.exp < 20)

  let leather = armor 700 LeatherArmor 2 False
      outWear = step (Wear 700) (addToPack [leather] base)
      outRust = step Wait
        (vulnerablePlayer
          (setMonster (adjacent 15 Aquator 20) outWear.game))
  check "an aquator rusts worn armor"
    (maybe False (\i => i.enchant == 1) (findPackItem outRust.game 700))

  let gLep = setPlayerStats (\p => { gold := 100 } p)
               (vulnerablePlayer
                 (setMonster (adjacent 16 Leprechaun 20) base))
      outLep = step Wait gLep
  check "a leprechaun steals gold"
    (outLep.game.player.gold < 100)

  let gNymph = vulnerablePlayer
                 (setMonster (adjacent 17 Nymph 20)
                   (addToPack [potion 701 PotionHealing] base))
      outNymph = step Wait gNymph
  check "a nymph steals a pack item"
    (not (elem 701 outNymph.game.player.inventory)
     && (case find (\i => i.id == 701) outNymph.game.items of
           Just i => i.location == CarriedBy 17
           Nothing => False))

  let carried = MkItem 702 (Potion PotionHealing) (CarriedBy 18)
                          1 0 False 0 False 0
      gDrop = { items := [carried] }
                (setPlayerStats (\p => { strength := 100, level := 100 } p)
                  (setMonster (MkMonster 18 Nymph (MkCoord 5 5)
                                          1 1 Chasing []) base))
      outDrop = step (Move E) gDrop
  check "a killed monster drops carried items"
    (case find (\i => i.id == 702) outDrop.game.items of
       Just i => i.location == OnFloor 1 (MkCoord 5 5)
       Nothing => False)

  let outTroll = step Wait
        (setMonster (MkMonster 19 Troll (MkCoord 10 5)
                                5 20 Chasing []) base)
  check "a troll regenerates"
    (maybe False (\m => m.hp == 6) (monsterById 19 outTroll.game))

  let dragon = MkMonster 21 Dragon (MkCoord 10 5) 50 50 Chasing []
      breathOutcomes : List Outcome
      breathOutcomes =
        [ step Wait ({ rng := fromSeed k }
                      (vulnerablePlayer (setMonster dragon base)))
        | k <- [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15] ]
  check "a dragon sometimes breathes fire at range"
    (any (hasMessageContaining "breathes fire") breathOutcomes)

  let cancelledDragon = { statuses := [MkStatus Cancelled 1] } dragon
      cancelledDragonOutcomes : List Outcome
      cancelledDragonOutcomes =
        [ step Wait ({ rng := fromSeed k }
                      (vulnerablePlayer (setMonster cancelledDragon base)))
        | k <- [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15] ]
  check "a cancelled dragon cannot breathe fire"
    (not (any (hasMessageContaining "breathes fire")
              cancelledDragonOutcomes))
  check "a cancelled dragon leaves the player unharmed at range"
    (all (\o => o.game.player.hp == 100) cancelledDragonOutcomes)

  let ice = MkMonster 24 IceMonster (MkCoord 5 5) 10 10 Chasing []
      iceOutcomes : Bool -> List Outcome
      iceOutcomes cancelled =
        [ step Wait ({ rng := fromSeed k }
                      (vulnerablePlayer
                        (setMonster
                          (if cancelled
                              then { statuses := [MkStatus Cancelled 1] } ice
                              else ice)
                          base)))
        | k <- [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15] ]
  check "an ice monster sometimes freezes the player"
    (any (\o => hasStatus Held o.game.player) (iceOutcomes False))
  check "a cancelled ice monster cannot freeze the player"
    (not (any (\o => hasStatus Held o.game.player) (iceOutcomes True)))

  let outFlytrap = step Wait
        (setMonster (MkMonster 22 VenusFlytrap (MkCoord 10 5)
                                20 20 Chasing []) base)
  check "a venus flytrap stays put"
    (maybe False (\m => m.pos == MkCoord 10 5)
       (monsterById 22 outFlytrap.game))

  let flytrap = adjacent 23 VenusFlytrap 20
      outFirst = step Wait (vulnerablePlayer (setMonster flytrap base))
      outSecond = step Wait outFirst.game
  check "the first venus flytrap hit deals one damage"
    (outFirst.game.player.hp == 99 && outFirst.game.vfHits == 1)
  check "a venus flytrap hit escalates"
    (outSecond.game.player.hp == 97 && outSecond.game.vfHits == 2)

  let heldGame = { flytrapHold := True } base
      heldMoves = [Move E, Move E, Move E, Move E, Move E]
      outHeldMoves = foldl (\gg, c => (step c gg).game) heldGame heldMoves
  check "a venus flytrap hold outlasts the old three-turn timer"
    (outHeldMoves.flytrapHold
     && outHeldMoves.player.pos == base.player.pos
     && outHeldMoves.turn == 5)

  let awayFlytrap = MkMonster 26 VenusFlytrap (MkCoord 6 5) 20 20 Chasing []
      gAwayFlytrap = { flytrapHold := True }
                       (setMonster awayFlytrap
                         (addToPack [wand 414 WandTeleportAway 5] base))
      outAwayFlytrap = step (Zap 414 E) gAwayFlytrap
  check "teleporting the flytrap away releases the hold"
    (not outAwayFlytrap.game.flytrapHold
     && maybe False (\m => m.pos /= MkCoord 6 5)
          (monsterById 26 outAwayFlytrap.game))

  let lowArmor : Game
      lowArmor =
        setPlayerStats (\p => { hp := 100, maxHp := 100, armor := 0 } p)
          (setMonster (MkMonster 24 VenusFlytrap (MkCoord 5 5)
                                  20 20 Chasing [])
            ({ vfHits := 3 } base))
      missOutcomes : List Outcome
      missOutcomes =
        [ step Wait ({ rng := fromSeed k } lowArmor) | k <- [0..63] ]
  check "a missed venus flytrap attack still deals its counter"
    (isJust (find (\o => hasMessageContaining "misses" o
                           && o.game.player.hp == 97
                           && o.game.vfHits == 3)
                  missOutcomes))

  let gKillFlytrap = { flytrapHold := True }
        (withStatus Held 5
          (setPlayerStats (\p => { strength := 100, level := 100 } p)
            ({ vfHits := 2 }
              (setMonster (MkMonster 25 VenusFlytrap (MkCoord 5 5)
                                      1 1 Chasing []) base))))
      outKillFlytrap = step (Move E) gKillFlytrap
  check "killing a venus flytrap resets its damage counter"
    (outKillFlytrap.game.vfHits == 0)
  check "killing a venus flytrap releases the player"
    (not outKillFlytrap.game.flytrapHold
     && not (hasStatus Held outKillFlytrap.game.player))

  let gDescendHold = { flytrapHold := True }
        (setPlayerStats (\p => { pos := MkCoord 47 8 } p) base)
      outDescendHold = step Descend gDescendHold
  check "descending releases a venus flytrap hold"
    (outDescendHold.game.depth == 2
     && not outDescendHold.game.flytrapHold)

playerStatusTests : IO ()
playerStatusTests = do
  let outSleep = step (Move E) (withStatus Sleeping 5 base)
  check "a sleeping player cannot move"
    (outSleep.turnConsumed
     && outSleep.game.player.pos == base.player.pos
     && hasMessage "You are asleep." outSleep)

  let outPara = step (Move E) (withStatus Paralyzed 5 base)
  check "a paralyzed player cannot move"
    (outPara.turnConsumed
     && outPara.game.player.pos == base.player.pos
     && hasMessage "You are paralyzed." outPara)

  let outHeld = step (Move E) (withStatus Held 5 base)
  check "a held player cannot move"
    (outHeld.turnConsumed
     && outHeld.game.player.pos == base.player.pos
     && hasMessage "You are held in place." outHeld)

  let weak = MkMonster 30 Emu (MkCoord 5 5) 1 1 Chasing []
      gHeldAttack = setPlayerStats (\p => { strength := 100, level := 100 } p)
                      (withStatus Held 5 (setMonster weak base))
      outHeldAttack = step (Move E) gHeldAttack
  check "a held player can still attack"
    (outHeldAttack.turnConsumed
     && isNothing (monsterById 30 outHeldAttack.game))

trapEffectTests : IO ()
trapEffectTests = do
  let gSleep = setTraps [MkTrap (MkCoord 5 5) Sleep False] base
      outSleep = step (Move E) gSleep
  check "a sleep trap puts the player to sleep"
    (hasStatus Sleeping outSleep.game.player
     && hasMessage "A strange white mist envelops you and you fall asleep"
          outSleep)
  check "a triggered sleep trap is revealed"
    (case (currentLevel outSleep.game).traps of
       [t] => t.revealed
       _ => False)

  let gBear = setTraps [MkTrap (MkCoord 5 5) Bear False] base
      outBear = step (Move E) gBear
  check "a bear trap holds the player"
    (hasStatus Held outBear.game.player
     && outBear.game.player.hp == base.player.hp)

  let gDart = { rng := fromSeed dartHitSeed }
                 (setTraps [MkTrap (MkCoord 5 5) DartTrap False] base)
      outDart = step (Move E) gDart
  check "a dart trap damages the player"
    (outDart.game.player.hp < base.player.hp
     && not (hasMessageContaining "You take" outDart))
  check "a dart hit reports the shoulder wound"
    (hasMessage "a small dart just hit you in the shoulder" outDart)

  let gDartMiss = { rng := fromSeed dartMissSeed }
                    (setTraps [MkTrap (MkCoord 5 5) DartTrap False] base)
      outDartMiss = step (Move E) gDartMiss
  check "a dart that misses does no damage"
    (outDartMiss.game.player.hp == base.player.hp
     && outDartMiss.game.player.strength == base.player.strength
     && hasMessage "a small dart whizzes by your ear and vanishes"
          outDartMiss)

  let gDartPoison = { rng := fromSeed dartPoisonsSeed }
                      (setTraps [MkTrap (MkCoord 5 5) DartTrap False] base)
      outDartPoison = step (Move E) gDartPoison
  check "a failed poison save costs one strength"
    (outDartPoison.game.player.strength
       == max 0 (base.player.strength - 1)
     && hasMessage "You feel weaker." outDartPoison)

  let gDartSaved = { rng := fromSeed dartSavedSeed }
                     (setTraps [MkTrap (MkCoord 5 5) DartTrap False] base)
      outDartSaved = step (Move E) gDartSaved
  check "a successful poison save keeps strength"
    (outDartSaved.game.player.strength == base.player.strength
     && outDartSaved.game.player.hp < base.player.hp)

  let leather = armor 703 LeatherArmor 2 False
      gWorn = step (Wear 703) (addToPack [leather] base)
      gRust = setTraps [MkTrap (MkCoord 5 5) Rust False] gWorn.game
      outRustTrap = step (Move E) gRust
  check "a rust trap weakens unprotected armor"
    (maybe False (\i => i.enchant == 1) (findPackItem outRustTrap.game 703))

  let gMysterious = { rng := fromSeed 0 }
                      (setTraps [MkTrap (MkCoord 5 5) Mysterious False] base)
      outMysterious = step (Move E) gMysterious
  check "a mysterious trap picks a deterministic effect"
    (hasMessage "You suddenly feel very thirsty." outMysterious
     && outMysterious.game.player.pos == MkCoord 5 5)

  let gColorTrap = { rng := fromSeed 1 }
                     (setTraps [MkTrap (MkCoord 5 5) Mysterious False] base)
      outColorTrap = step (Move E) gColorTrap
  check "a mysterious trap can produce a coloured message"
    (hasMessage "The light in here suddenly seems violet." outColorTrap)

public export
run : IO ()
run = do
  appearanceTests
  scrollTests
  potionDetectionTests
  wandTests
  ringTests
  throwTests
  monsterStatusTests
  monsterAbilityTests
  playerStatusTests
  trapEffectTests
  putStrLn "M4 tests passed"
