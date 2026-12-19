||| Monster waking.
|||
||| Rogue 5.4.4 has no sleep flag: every visible monster that is not
||| running consumes `rnd(3)` in `wake_monster`.  Mean monsters start
||| running on a nonzero roll (two times in three), greedy monsters start
||| unconditionally, and a stealth ring or levitation blocks the mean
||| wake.  These tests pin that contract, including the RNG consumption
||| for harmless sleepers.
module WakeTest

import Data.List
import Data.Maybe
import LambdaRogue.Core.Dungeon
import LambdaRogue.Core.Game
import LambdaRogue.Core.Geometry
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

withoutMonsters : Game -> Game
withoutMonsters g =
  let lvl : Level
      lvl = { monsters := [] } (currentLevel g)
  in updateCurrentLevel (const lvl) g

setPlayer : Coord -> Game -> Game
setPlayer c g =
  let p : Player
      p = { pos := c } g.player
  in { player := p } g

setMonster : Monster -> Game -> Game
setMonster m g =
  let lvl : Level
      lvl = { monsters := [m] } (currentLevel g)
  in updateCurrentLevel (const lvl) g

monsterById : MonsterId -> Game -> Maybe Monster
monsterById i g = find (\m => m.id == i) (currentLevel g).monsters

withStatus : StatusKind -> Int32 -> Game -> Game
withStatus k turns g =
  let p : Player
      p = { statuses := MkStatus k turns :: g.player.statuses } g.player
  in { player := p } g

||| Put a ring on the left hand without spending a turn.
wearRing : ItemId -> RingKind -> Game -> Game
wearRing iid k g =
  let it = MkItem iid (Ring k) InPack 1 0 False 0 False 0
      p : Player
      p = { leftRing := Just iid
          , inventory := iid :: g.player.inventory } g.player
  in { items := it :: g.items, player := p } g

||| A monster standing in the sample level's first room, in sight of the
||| player at (5,5).
visibleGame : MonsterKind -> Game
visibleGame k =
  setMonster (MkMonster 1 k (MkCoord 8 5) 100 100 Asleep [])
    (setPlayer (MkCoord 5 5) (withoutMonsters sampleGame))

stepWithSeed : Bits64 -> Game -> Outcome
stepWithSeed s g = step Wait ({ rng := fromSeed s } g)

firstSeedWhere : (Bits64 -> Bool) -> Bits64
firstSeedWhere p = go 0
  where
    go : Bits64 -> Bits64
    go s = if p s then s else go (s + 1)

||| First seed whose wake roll is nonzero: a mean monster wakes.
wakeSeed : Bits64
wakeSeed = firstSeedWhere (\s => fst (uniform 3 (fromSeed s)) /= 0)

||| First seed whose wake roll is zero: a mean monster stays asleep.
keepSeed : Bits64
keepSeed = firstSeedWhere (\s => fst (uniform 3 (fromSeed s)) == 0)

stateOf : MonsterId -> Outcome -> Maybe MonsterState
stateOf i out = map (.state) (monsterById i out.game)

posOf : MonsterId -> Outcome -> Maybe Coord
posOf i out = map (.pos) (monsterById i out.game)

rngAfterRoll : Bits64 -> Rng
rngAfterRoll s = snd (uniform 3 (fromSeed s))

meanKinds : List MonsterKind
meanKinds =
  [ Aquator, Dragon, Emu, VenusFlytrap, Griffin, Hobgoblin, Kestrel
  , Medusa, Quagga, Rattlesnake, Snake, Troll, BlackUnicorn, Vampire
  , Zombie
  ]

nonMeanKinds : List MonsterKind
nonMeanKinds =
  [ Bat, Centaur, IceMonster, Jabberwock, Leprechaun, Nymph, Orc
  , Phantom, Wraith, Xeroc, Yeti
  ]

public export
run : IO ()
run = do
  check "the original mean monsters carry Mean"
    (all (\k => hasAbility Mean k) meanKinds)
  check "the other monsters are not mean"
    (all (\k => not (hasAbility Mean k)) nonMeanKinds)

  let wakeOut = stepWithSeed wakeSeed (visibleGame Snake)
  check "a mean monster wakes on a nonzero roll"
    (stateOf 1 wakeOut == Just Chasing)
  check "a newly woken monster moves on the same turn"
    (posOf 1 wakeOut == Just (MkCoord 7 5))
  check "a wake reports the MonsterWoke event"
    (any (\e => case e of
                  MonsterWoke i => i == 1
                  _ => False)
         wakeOut.events)

  let stayOut = stepWithSeed keepSeed (visibleGame Emu)
  check "a mean monster stays asleep on a zero roll"
    (stateOf 1 stayOut == Just Asleep)
  check "a failed mean wake consumes exactly one roll"
    (stayOut.game.rng == rngAfterRoll keepSeed)

  let harmless = stepWithSeed wakeSeed (visibleGame Centaur)
  check "a non-mean monster never wakes on sight"
    (stateOf 1 harmless == Just Asleep)
  check "a harmless sleeper still consumes the wake roll"
    (harmless.game.rng == rngAfterRoll wakeSeed)

  let greedy = stepWithSeed keepSeed (visibleGame Orc)
  check "a greedy monster wakes even on a zero roll"
    (stateOf 1 greedy == Just Chasing)
  check "a greedy wake consumes the roll first"
    (greedy.game.rng /= fromSeed keepSeed)

  let stealthMean = stepWithSeed wakeSeed
                      (wearRing 900 RingStealth (visibleGame Emu))
  check "a stealth ring blocks the mean wake"
    (stateOf 1 stealthMean == Just Asleep)
  check "a blocked mean wake still consumes the roll"
    (stealthMean.game.rng == rngAfterRoll wakeSeed)

  let levMean = stepWithSeed wakeSeed
                  (withStatus Levitated 20 (visibleGame Emu))
  check "levitation blocks the mean wake"
    (stateOf 1 levMean == Just Asleep)

  let stealthGreedy = stepWithSeed keepSeed
                        (wearRing 901 RingStealth (visibleGame Orc))
  check "a stealth ring does not block the greedy wake"
    (stateOf 1 stealthGreedy == Just Chasing)

  let blindOut = stepWithSeed wakeSeed
                   (withStatus Blinded 20 (visibleGame Emu))
  check "a blind player does not wake a monster"
    (stateOf 1 blindOut == Just Asleep)
  check "a blind player consumes no wake roll"
    (blindOut.game.rng == fromSeed wakeSeed)

  let farGame = setPlayer (MkCoord 4 5) (withoutMonsters sampleGame)
      farMonster = MkMonster 1 Emu (MkCoord 36 5) 100 100 Asleep []
      farOut = stepWithSeed wakeSeed (setMonster farMonster farGame)
  check "a monster outside sight does not roll"
    (farOut.game.rng == fromSeed wakeSeed)
  check "a monster outside sight stays asleep"
    (stateOf 1 farOut == Just Asleep)

  let phantomGame = setMonster
                      (MkMonster 1 Phantom (MkCoord 8 5) 100 100 Asleep [])
                      (setPlayer (MkCoord 5 5) (withoutMonsters sampleGame))
      hiddenPhantom = stepWithSeed wakeSeed phantomGame
  check "a concealed sleeping phantom consumes no wake roll"
    (hiddenPhantom.game.rng == fromSeed wakeSeed)
  check "a concealed sleeping phantom stays asleep"
    (stateOf 1 hiddenPhantom == Just Asleep)

  let adjacentPhantom = stepWithSeed wakeSeed
        (setMonster (MkMonster 1 Phantom (MkCoord 6 5) 100 100 Asleep [])
          (setPlayer (MkCoord 5 5) (withoutMonsters sampleGame)))
      seenPhantom = stepWithSeed wakeSeed
        (withStatus SeeInvisible 20 phantomGame)
      cancelledPhantom = stepWithSeed wakeSeed
        (setMonster (MkMonster 1 Phantom (MkCoord 8 5) 100 100 Asleep
                      [MkStatus Cancelled 1])
          (setPlayer (MkCoord 5 5) (withoutMonsters sampleGame)))
  check "adjacent, seen-invisible and cancelled phantoms consume the wake roll"
    (adjacentPhantom.game.rng == rngAfterRoll wakeSeed
     && seenPhantom.game.rng == rngAfterRoll wakeSeed
     && cancelledPhantom.game.rng == rngAfterRoll wakeSeed)
