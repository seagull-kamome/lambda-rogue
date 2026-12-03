||| Intrinsic random movement for bats and phantoms.
|||
||| The original `chase.c` does not give these monsters an "erratic"
||| ability flag; it hard-codes `rnd(2) == 0` for bats and
||| `rnd(5) == 0` for phantoms before the ordinary chase logic.
module ErraticTest

import Data.List
import Data.Maybe
import LambdaRogue.Core.Dungeon
import LambdaRogue.Core.Game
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

monsterAt : Coord -> MonsterKind -> List Status -> Game
monsterAt c k ss =
  let lvl : Level
      lvl = { monsters := [MkMonster 1 k c 100 100 Chasing ss] }
              (currentLevel (withoutMonsters sampleGame))
  in updateCurrentLevel (const lvl) (withoutMonsters sampleGame)

monsterById : MonsterId -> Game -> Maybe Monster
monsterById i g = find (\m => m.id == i) (currentLevel g).monsters

stepWithSeed : Bits64 -> Coord -> MonsterKind -> Outcome
stepWithSeed s c k =
  step Wait ({ rng := fromSeed s } (monsterAt c k []))

firstSeedWhere : (Bits64 -> Bool) -> Bits64
firstSeedWhere p = go 0
  where
    go : Bits64 -> Bits64
    go s = if p s then s else go (s + 1)

movedTo : Coord -> Outcome -> Bool
movedTo c out =
  maybe False (\m => m.pos == c) (monsterById 1 out.game)

public export
run : IO ()
run = do
  let phantomRandomSeed = firstSeedWhere
        (\s => fst (uniform 5 (fromSeed s)) == 0
               && not (movedTo (MkCoord 7 5)
                         (stepWithSeed s (MkCoord 8 5) Phantom)))
      phantomRandom = stepWithSeed phantomRandomSeed (MkCoord 8 5) Phantom
  check "a phantom wanders on its one-in-five roll"
    (not (movedTo (MkCoord 7 5) phantomRandom)
     && not (movedTo (MkCoord 8 5) phantomRandom))

  let phantomChaseSeed = firstSeedWhere
        (\s => fst (uniform 5 (fromSeed s)) /= 0
               && movedTo (MkCoord 7 5)
                    (stepWithSeed s (MkCoord 8 5) Phantom))
      phantomChase = stepWithSeed phantomChaseSeed (MkCoord 8 5) Phantom
  check "a phantom chases on the other four-in-five rolls"
    (movedTo (MkCoord 7 5) phantomChase)

  let batRandomSeed = firstSeedWhere
        (\s => fst (uniform 2 (fromSeed s)) == 0
               && not (movedTo (MkCoord 5 5)
                         (stepWithSeed s (MkCoord 6 5) Bat))
               && not (movedTo (MkCoord 6 5)
                         (stepWithSeed s (MkCoord 6 5) Bat)))
      batRandom = stepWithSeed batRandomSeed (MkCoord 6 5) Bat
  check "a bat wanders on half of its rolls"
    (not (movedTo (MkCoord 5 5) batRandom)
     && not (movedTo (MkCoord 6 5) batRandom))

  let batChaseSeed = firstSeedWhere
        (\s => fst (uniform 2 (fromSeed s)) /= 0
               && movedTo (MkCoord 5 5)
                    (stepWithSeed s (MkCoord 6 5) Bat))
      batChase = stepWithSeed batChaseSeed (MkCoord 6 5) Bat
  check "a bat chases on the other half"
    (movedTo (MkCoord 5 5) batChase)
