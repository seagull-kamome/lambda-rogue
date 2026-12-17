||| `runto` tests.
|||
||| The original `runto()` sets `ISRUN` and clears `ISHELD`.  It is called
||| from `fight()` (melee and thrown weapons), from the beam wands, and
||| from drain life.  A newly created monster, a polymorphed monster and a
||| monster moved by teleport away follow different paths, which these
||| tests pin down separately.
module RuntoTest

import Data.List
import Data.Maybe
import LambdaRogue.Core.Combat
import LambdaRogue.Core.Dungeon
import LambdaRogue.Core.Game
import LambdaRogue.Core.Geometry
import LambdaRogue.Core.Item
import LambdaRogue.Core.Monster
import LambdaRogue.Core.Rng
import LambdaRogue.Core.Types
import System

check : String -> Bool -> IO ()
check name ok =
  if ok
     then putStrLn ("ok   " ++ name)
     else do
       putStrLn ("FAIL " ++ name)
       exitFailure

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

withStatus : StatusKind -> Int32 -> Game -> Game
withStatus k turns =
  setPlayerStats (\p => { statuses := MkStatus k turns :: p.statuses } p)

setMonster : Monster -> Game -> Game
setMonster m g =
  let lvl0 = currentLevel g
      lvl : Level
      lvl = { monsters := [m] } lvl0
  in updateCurrentLevel (const lvl) g

setMonsters : List Monster -> Game -> Game
setMonsters ms g =
  updateCurrentLevel (\l => { monsters := ms } l) g

addToPack : List Item -> Game -> Game
addToPack items g =
  let p : Player
      p = { inventory := map (.id) items ++ g.player.inventory } g.player
  in { items := g.items ++ items, player := p } g

monsterHas : StatusKind -> Monster -> Bool
monsterHas k m = any (\s => s.statusKind == k) m.statuses

monsterById : MonsterId -> Game -> Maybe Monster
monsterById i g = find (\m => m.id == i) (currentLevel g).monsters

hasEvent : (Event -> Bool) -> Outcome -> Bool
hasEvent p out = any p out.events

missedAgainst : MonsterId -> Outcome -> Bool
missedAgainst i out =
  hasEvent (\e => case e of
                    PlayerAttacked j d => j == i && d == 0
                    _ => False) out

released : MonsterId -> Outcome -> Bool
released i out =
  maybe False (\m => m.state == Chasing && not (monsterHas Held m))
    (monsterById i out.game)

scroll : ItemId -> ScrollKind -> Item
scroll iid k = MkItem iid (Scroll k) InPack 1 0 False 0 False 0

wand : ItemId -> WandKind -> Int32 -> Item
wand iid k charges = MkItem iid (Wand k) InPack 1 0 False charges False 0

weapon : ItemId -> WeaponKind -> Int32 -> Bool -> Item
weapon iid k ench cursed = MkItem iid (Weapon k) InPack 1 ench cursed 0 False ench

potion : ItemId -> PotionKind -> Item
potion iid k = MkItem iid (Potion k) InPack 1 0 False 0 False 0

||| A monster used by the beam-wand seed search.  The magic saving throw
||| only depends on the kind's level and the RNG.
beamTestMonster : MonsterKind -> Monster
beamTestMonster k = MkMonster 1 k (MkCoord 6 5) 100 100 Awake []

failedMagicSaveSeed : MonsterKind -> Bits64 -> Bits64
failedMagicSaveSeed k s =
  if fst (monsterMagicSave (beamTestMonster k) (fromSeed s))
     then failedMagicSaveSeed k (s + 1)
     else s

base : Game
base = withoutMonsters sampleGame

public export
run : IO ()
run = do
  -- Create monster appears non-running.  Blinding the player keeps the
  -- first monster turn from spending a wake roll, so this checks the
  -- spawn state itself rather than a later wake.
  let gCreate = withStatus Blinded 10
                  (addToPack [scroll 700 ScrollCreateMonster] base)
      outCreate = step (Read 700) gCreate
      created = case (currentLevel outCreate.game).monsters of
                  [m] => Just m
                  _ => Nothing
  check "create monster leaves the new monster non-running"
    (maybe False (\m => m.state == Asleep) created)

  -- Teleport away sets ISRUN directly, without calling runto(), so the
  -- monster keeps ISHELD.
  let heldRat = MkMonster 1 Emu (MkCoord 6 5) 100 100 Asleep
                         [MkStatus Held 10]
      gAway = setMonster heldRat
                (addToPack [wand 701 WandTeleportAway 5] base)
      outAway = step (Zap 701 E) gAway
  check "teleport away starts the monster chasing and keeps its hold"
    (maybe False (\m => m.state == Chasing && monsterHas Held m)
       (monsterById 1 outAway.game))

  -- A lightning hit goes through runto(), which clears the hold.  Blindness
  -- keeps a mean target from waking on its own during the same turn, so
  -- only runto() can explain the resulting Chasing state.
  let heldEmu = MkMonster 1 Emu (MkCoord 6 5) 100 100 Asleep
                         [MkStatus Held 10]
      gBolt = { rng := fromSeed (failedMagicSaveSeed Emu 0) }
                (withStatus Blinded 10
                  (setMonster heldEmu
                    (addToPack [wand 702 WandLightning 5] base)))
      outBolt = step (Zap 702 E) gBolt
  check "a lightning hit starts the target chasing and clears its hold"
    (maybe False (\m => m.state == Chasing && not (monsterHas Held m))
       (monsterById 1 outBolt.game))

  -- A thrown weapon uses fight(), so it runs the target; a thrown potion
  -- does not and leaves a non-mean sleeper alone.
  let sleeper = MkMonster 1 Emu (MkCoord 6 5) 100 100 Asleep []
      gThrow = withStatus Blinded 10
                 (setMonster sleeper
                   (addToPack [weapon 703 Dagger 0 False] base))
      outThrow = step (Throw 703 E) gThrow
  check "a thrown weapon starts the target chasing"
    (maybe False (\m => m.state == Chasing) (monsterById 1 outThrow.game))

  let potionTarget = MkMonster 1 Centaur (MkCoord 6 5) 100 100 Asleep []
      gPotion = setMonster potionTarget
                  (addToPack [potion 704 PotionHealing] base)
      outPotion = step (Throw 704 E) gPotion
  check "a thrown potion leaves the target asleep"
    (maybe False (\m => m.state == Asleep) (monsterById 1 outPotion.game))

  -- Drain life runs every survivor.
  let targets = [ MkMonster 1 Emu (MkCoord 6 5) 100 100 Asleep []
                , MkMonster 2 Orc (MkCoord 7 5) 100 100 Asleep []
                ]
      gDrain = withStatus Blinded 10
                 (setPlayerStats (\p => { hp := 10 } p)
                   (setMonsters targets
                     (addToPack [wand 705 WandDrainLife 5] base)))
      outDrain = step (Zap 705 E) gDrain
  check "drain life starts the survivors chasing"
    (maybe False (\m => m.state == Chasing) (monsterById 1 outDrain.game)
     && maybe False (\m => m.state == Chasing) (monsterById 2 outDrain.game))

  -- A melee attack calls runto() before the hit roll, releasing a held
  -- target on both a miss and a hit.
  let heldDragon = setMonster
                     (MkMonster 4 Dragon (MkCoord 5 5) 100 100 Chasing
                        [MkStatus Held 10])
                     (setPlayerStats (\p => { hp := 100, maxHp := 100 } p)
                       base)
      attempts = map (\s => step (Move E)
                          ({ rng := fromSeed s } heldDragon))
                     (the (List Bits64) [1 .. 50])
      misses = filter (missedAgainst 4) attempts
      hits = filter (not . missedAgainst 4) attempts
  check "attacking a held monster releases it on a miss"
    (not (null misses) && all (released 4) misses)
  check "attacking a held monster releases it on a hit"
    (not (null hits) && all (released 4) hits)
