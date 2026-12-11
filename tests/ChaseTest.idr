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

setPreviousRoom : Maybe Room -> Game -> Game
setPreviousRoom r g = { previousRoom := r } g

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

isDoorTile : Tile -> Bool
isDoorTile (Door _) = True
isDoorTile _ = False

rowMajorRoomExits : Level -> Room -> List Coord
rowMajorRoomExits lvl r =
  filter (\c => maybe False isDoorTile (tileAt lvl.tiles c))
    [ MkCoord x y
    | y <- range (r.y - 1) (r.y + r.h)
    , x <- range (r.x - 1) (r.x + r.w)
    , x == r.x - 1 || x == r.x + r.w
      || y == r.y - 1 || y == r.y + r.h
    ]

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

  let routed = stepWithSeed 0 (chaseGame (MkCoord 32 8) (MkCoord 18 5))
  check "a chaser in another room heads for its room exit"
    (movedTo (MkCoord 19 5) routed)
  check "the room exit overrides the direct chase step"
    (not (movedTo (MkCoord 19 6) routed))

  let nearest = stepWithSeed 0
                  (setTileAt (MkCoord 22 9) (Door Closed)
                     (chaseGame (MkCoord 32 8) (MkCoord 18 9)))
  check "the nearest room exit wins"
    (movedTo (MkCoord 19 9) nearest)

  let exitTie = stepWithSeed 0
                  (setTileAt (MkCoord 22 9) (Door Closed)
                     (chaseGame (MkCoord 32 7) (MkCoord 18 9)))
  check "hand-built exits keep row-major order"
    (movedTo (MkCoord 19 8) exitTie)

  let generatedLevels =
        [generateLevel d 1 1 (fromSeed (cast d * 1000 + 7))
        | d <- range 2 26]
  check "generated room exits keep every boundary door"
    (all (\gl => all (\r =>
             let exits = roomExits gl.level r
                 scan = rowMajorRoomExits gl.level r
             in length exits == length scan
                && all (\c => elem c scan) exits
                && all (\c => elem c exits) scan)
           gl.level.rooms)
         generatedLevels)
  check "generated room exits follow the door-construction order"
    (any (\gl => any (\r => roomExits gl.level r
                             /= rowMajorRoomExits gl.level r)
                     gl.level.rooms)
         generatedLevels)

  let corridor = stepWithSeed 0 (chaseGame (MkCoord 40 5) (MkCoord 26 5))
  check "a corridor chaser keeps chasing directly"
    (movedTo (MkCoord 27 5) corridor)

  let doorRouteGame =
        setTileAt (MkCoord 29 5) (Door Open)
          (setTileAt (MkCoord 23 6) Corridor
            (setTileAt (MkCoord 22 6) Corridor
              (chaseGame (MkCoord 35 8) (MkCoord 22 5))))
      doorRoute = stepWithSeed 0 doorRouteGame
  check "a chaser on a door follows the passage to its far exit"
    (movedTo (MkCoord 23 5) doorRoute)
  check "the passage exit overrides the direct diagonal step"
    (not (movedTo (MkCoord 23 6) doorRoute))

  let onlyDoor = stepWithSeed 0 (chaseGame (MkCoord 5 5) (MkCoord 22 5))
  check "a door chaser with no other exit closes in directly"
    (movedTo (MkCoord 21 5) onlyDoor)

  let proomTiles =
        setTileAt (MkCoord 29 5) (Door Open)
          (setTileAt (MkCoord 1 5) (Door Open)
            (setTileAt (MkCoord 22 5) Floor
              (chaseGame (MkCoord 29 5) (MkCoord 18 5))))
      proomGame = setPreviousRoom (Just (MkRoom 30 2 20 8 False))
                    proomTiles
      proomRoute = stepWithSeed 0 proomGame
  check "a door-bound player is chased through the room just left"
    (movedTo (MkCoord 17 5) proomRoute)
  check "the remembered room overrides the direct step to the door"
    (not (movedTo (MkCoord 19 5) proomRoute))

  let noProomGame = setPreviousRoom Nothing proomTiles
      noProom = stepWithSeed 0 noProomGame
  check "without a remembered room the chaser still closes in directly"
    (movedTo (MkCoord 19 5) noProom)
