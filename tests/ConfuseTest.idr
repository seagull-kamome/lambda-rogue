||| Confuse-monster persistence.
|||
||| The original `CANHUH` flag has no timer: it stays armed until a
||| successful melee or thrown-weapon hit consumes it.  The charge is
||| also spent when that hit kills the target.
module ConfuseTest

import Data.List
import Data.Maybe
import LambdaRogue.Core.Dungeon
import LambdaRogue.Core.Game
import LambdaRogue.Core.Message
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

hasMessage : String -> Outcome -> Bool
hasMessage text out = any (\m => m.text == text) out.messages

withoutMonsters : Game -> Game
withoutMonsters g =
  let lvl : Level
      lvl = { monsters := [] } (currentLevel g)
  in updateCurrentLevel (const lvl) g

scroll : ItemId -> ScrollKind -> Item
scroll iid k = MkItem iid (Scroll k) InPack 1 0 False 0 False 0

weapon : ItemId -> WeaponKind -> Item
weapon iid k = MkItem iid (Weapon k) InPack 1 0 False 0 False 0

potion : ItemId -> PotionKind -> Item
potion iid k = MkItem iid (Potion k) InPack 1 0 False 0 False 0

addToPack : List Item -> Game -> Game
addToPack items g =
  let p : Player
      p = { inventory := map (.id) items ++ g.player.inventory } g.player
  in { items := g.items ++ items, player := p } g

setMonster : Monster -> Game -> Game
setMonster m g =
  let lvl : Level
      lvl = { monsters := [m] } (currentLevel g)
  in updateCurrentLevel (const lvl) g

setPlayerStats : (Player -> Player) -> Game -> Game
setPlayerStats f g =
  let p : Player
      p = f g.player
  in { player := p } g

monsterById : MonsterId -> Game -> Maybe Monster
monsterById i g = find (\m => m.id == i) (currentLevel g).monsters

monsterHas : StatusKind -> Monster -> Bool
monsterHas k m = any (\s => s.statusKind == k) m.statuses

statusRemaining : StatusKind -> Monster -> Maybe Int32
statusRemaining k m = map (.remaining) (find (\s => s.statusKind == k) m.statuses)

confusedMonster : Coord -> List Status -> Game
confusedMonster c ss =
  setMonster (MkMonster 1 Emu c 100 100 Chasing ss)
    (withoutMonsters sampleGame)

stepWithSeed : Bits64 -> Coord -> List Status -> Outcome
stepWithSeed s c ss =
  step Wait ({ rng := fromSeed s } (confusedMonster c ss))

firstSeedWhere : (Bits64 -> Bool) -> Bits64
firstSeedWhere p = go 0
  where
    go : Bits64 -> Bits64
    go s = if p s then s else go (s + 1)

missedAgainst : MonsterId -> Outcome -> Bool
missedAgainst i out =
  any (\e => case e of
               PlayerAttacked j d => j == i && d == 0
               _ => False) out.events

waitTimes : Nat -> Game -> Game
waitTimes n g = foldl (\acc, _ => (step Wait acc).game) g [1 .. n]

readConfuse : Game -> Outcome
readConfuse g =
  step (Read 700)
    (addToPack [scroll 700 ScrollConfuseMonster] (withoutMonsters g))

public export
run : IO ()
run = do
  let armed = readConfuse sampleGame
  check "the confuse scroll arms the next hit"
    (hasStatus ConfuseNext armed.game.player)

  let waited = waitTimes 60 armed.game
  check "the confuse scroll stays armed past fifty turns"
    (hasStatus ConfuseNext waited.player)

  let dragon = MkMonster 1 Dragon (MkCoord 5 5) 100 100 Chasing []
      attempts = map (\s => step (Move E)
                          ({ rng := fromSeed s } (setMonster dragon waited)))
                     (the (List Bits64) [1 .. 50])
      misses = filter (missedAgainst 1) attempts
  check "a missed attack leaves the hands glowing"
    (not (null misses)
     && all (\out => hasStatus ConfuseNext out.game.player) misses)

  let weak = MkMonster 2 Emu (MkCoord 5 5) 1 1 Chasing []
      strong = setPlayerStats (\p => { level := 100 } p) armed.game
      outKill = step (Move E) (setMonster weak strong)
  check "a killing hit consumes the confuse charge"
    (not (hasStatus ConfuseNext outKill.game.player))
  check "a killing hit stops the glowing"
    (hasMessage "Your hands stop glowing." outKill)

  let bigRat = MkMonster 3 Emu (MkCoord 6 5) 100 100 Awake []
      -- Level 100 makes the thrown dagger sure to hit.
      gThrow = setMonster bigRat
                 (addToPack [weapon 701 Dagger]
                   ({ player.level := 100 } armed.game))
      outThrow = step (Throw 701 E) gThrow
  check "a thrown weapon consumes the confuse charge"
    (not (hasStatus ConfuseNext outThrow.game.player))
  check "a thrown weapon confuses the target"
    (maybe False (monsterHas Confused) (monsterById 3 outThrow.game))
  check "a thrown hit stops the glowing"
    (hasMessage "Your hands stop glowing." outThrow)

  let gPotion = setMonster bigRat
                  (addToPack [potion 702 PotionHealing] armed.game)
      outPotion = step (Throw 702 E) gPotion
  check "a thrown potion leaves the hands glowing"
    (hasStatus ConfuseNext outPotion.game.player)

  let heldConfused =
        confusedMonster (MkCoord 6 5)
          [MkStatus Held 1, MkStatus Confused 0]
      waitedHeld = waitTimes 60 heldConfused
  check "a permanent monster confusion does not count down"
    (maybe False (\m => statusRemaining Confused m == Just 0)
       (monsterById 1 waitedHeld))

  let clearSeed = firstSeedWhere
        (\s => case monsterById 1
                        (stepWithSeed s (MkCoord 8 5)
                          [MkStatus Confused 0]).game of
                  Just m => not (monsterHas Confused m)
                  Nothing => False)
      cleared = stepWithSeed clearSeed (MkCoord 8 5)
                  [MkStatus Confused 0]
  check "a random move can clear a permanent confusion"
    (maybe False (\m => not (monsterHas Confused m))
       (monsterById 1 cleared.game))

  let keepSeed = firstSeedWhere
        (\s => case monsterById 1
                        (stepWithSeed s (MkCoord 8 5)
                          [MkStatus Confused 0]).game of
                  Just m => monsterHas Confused m
                  Nothing => False)
      kept = stepWithSeed keepSeed (MkCoord 8 5) [MkStatus Confused 0]
  check "an uncleared confusion keeps its permanent marker"
    (maybe False (\m => statusRemaining Confused m == Just 0)
       (monsterById 1 kept.game))

  let chaseSeed = firstSeedWhere
        (\s => fst (uniform 5 (fromSeed s)) == 0
               && maybe False (\m => m.pos == MkCoord 7 5)
                    (monsterById 1
                      (stepWithSeed s (MkCoord 8 5)
                        [MkStatus Confused 0]).game))
      chased = stepWithSeed chaseSeed (MkCoord 8 5) [MkStatus Confused 0]
  check "a confused monster chases on the one-in-five roll"
    (maybe False (\m => m.pos == MkCoord 7 5)
       (monsterById 1 chased.game))

  let randomSeed = firstSeedWhere
        (\s => fst (uniform 5 (fromSeed s)) /= 0
               && maybe False (\m => m.pos /= MkCoord 7 5)
                    (monsterById 1
                      (stepWithSeed s (MkCoord 8 5)
                        [MkStatus Confused 0]).game))
      wandered = stepWithSeed randomSeed (MkCoord 8 5)
                  [MkStatus Confused 0]
  check "a confused monster usually moves randomly"
    (maybe False (\m => m.pos /= MkCoord 7 5)
       (monsterById 1 wandered.game))
