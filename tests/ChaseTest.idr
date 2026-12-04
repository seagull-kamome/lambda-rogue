||| The greedy chase step.
|||
||| The original `chase.c` scans the eight neighbours with x outside y,
||| refuses diagonal steps unless both orthogonal cells are passable
||| (`diag_ok`), and breaks equal-distance ties with `rnd(++plcnt)`.
||| lambda-rogue now follows that scan; these tests pin the diagonal rule
||| and the tie-break roll.
module ChaseTest

import Data.List
import Data.Maybe
import LambdaRogue.Core.Dungeon
import LambdaRogue.Core.Game
import LambdaRogue.Core.Geometry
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

setTileAt : Coord -> Tile -> Game -> Game
setTileAt c t g =
  updateCurrentLevel (\l => { tiles := setTile c t l.tiles } l) g

monsterById : MonsterId -> Game -> Maybe Monster
monsterById i g = find (\m => m.id == i) (currentLevel g).monsters

||| A chasing emu with the player and the monster placed in the sample
||| level's open room.
chaseGame : Coord -> Coord -> Game
chaseGame playerPos monsterPos =
  setMonster (MkMonster 1 Emu monsterPos 100 100 Chasing [])
    (setPlayer playerPos (withoutMonsters sampleGame))

stepWithSeed : Bits64 -> Game -> Outcome
stepWithSeed s g = step Wait ({ rng := fromSeed s } g)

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
  let straightGame = chaseGame (MkCoord 5 5) (MkCoord 8 5)
      straight = stepWithSeed 0 straightGame
  check "a straight chase steps one cell toward the player"
    (movedTo (MkCoord 7 5) straight)
  check "a straight chase consumes no tie-break roll"
    (straight.game.rng == fromSeed 0)

  let diagonal = stepWithSeed 0 (chaseGame (MkCoord 5 5) (MkCoord 3 3))
  check "an open diagonal is allowed"
    (movedTo (MkCoord 4 4) diagonal)

  let blocked = stepWithSeed 0
                  (setTileAt (MkCoord 4 3) Rock
                    (chaseGame (MkCoord 5 5) (MkCoord 3 3)))
  check "a blocked orthogonal cell forbids the diagonal step"
    (not (movedTo (MkCoord 4 4) blocked))
  check "the monster still takes the next-best step"
    (movedTo (MkCoord 3 4) blocked)

  let detourGame = setTileAt (MkCoord 4 4) Rock
                     (chaseGame (MkCoord 5 5) (MkCoord 3 3))
      tieSeed = firstSeedWhere
                  (\s => fst (uniform 2 (fromSeed s)) == 0
                         && movedTo (MkCoord 4 3) (stepWithSeed s detourGame))
      tie = stepWithSeed tieSeed detourGame
  check "an equal-distance detour uses the tie-break roll"
    (movedTo (MkCoord 4 3) tie)

  let keepSeed = firstSeedWhere
                   (\s => fst (uniform 2 (fromSeed s)) /= 0
                          && movedTo (MkCoord 3 4) (stepWithSeed s detourGame))
      kept = stepWithSeed keepSeed detourGame
  check "the tie-break roll can keep the first candidate"
    (movedTo (MkCoord 3 4) kept)
