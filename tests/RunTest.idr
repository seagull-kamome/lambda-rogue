||| Running with Shift and a direction, and repeating a command with a
||| count typed before it.
module RunTest

import Data.List
import Data.Maybe
import LambdaRogue.App.Canvas
import LambdaRogue.App.Model
import LambdaRogue.App.Subs
import LambdaRogue.App.Update
import LambdaRogue.Core.Bitset
import LambdaRogue.Core.Dungeon
import LambdaRogue.Core.Fov
import LambdaRogue.Core.Game
import LambdaRogue.Core.Geometry
import LambdaRogue.Core.Replay
import LambdaRogue.Core.Run
import LambdaRogue.Core.Types
import System
import TermUI.Canvas
import TermUI.Input
import TermUI.Len
import TermUI.Program

%default covering

check : String -> Bool -> IO ()
check name ok =
  if ok
     then putStrLn ("ok   " ++ name)
     else do
       putStrLn ("FAIL " ++ name)
       exitFailure

||| The sample game with no monsters, the player moved to `c`.
at : Coord -> Game -> Game
at c g =
  let lvl = currentLevel g
      vis = compute lvl.tiles lvl.rooms c
  in { player := { pos := c } g.player, visible := vis } g

quiet : Game
quiet = updateCurrentLevel (\l => { monsters := [] } l) sampleGame

||| The sample corridor (y 5, x 23..29) bent: it turns north at x 26 and
||| the part to the east is filled in.
bent : Game
bent =
  updateCurrentLevel
    (\l => { tiles := foldl (\g, c => setTile c Corridor g)
                        (foldl (\g, c => setTile c Rock g) l.tiles
                               [MkCoord 27 5, MkCoord 28 5, MkCoord 29 5])
                        [MkCoord 26 4, MkCoord 26 3] } l)
    quiet

forked : Game
forked =
  updateCurrentLevel
    (\l => { tiles := setTile (MkCoord 24 6) Corridor l.tiles } l)
    quiet

press : Char -> Input
press c = Press (KChar c) noMods

isCount : Nat -> Maybe Msg -> Bool
isCount n (Just (CountDigit k)) = k == n
isCount _ _ = False

isWait : Maybe Msg -> Bool
isWait (Just (Do Wait)) = True
isWait _ = False

isRun : Dir -> Maybe Msg -> Bool
isRun d (Just (RunTo e)) = d == e
isRun _ _ = False

public export
run : IO ()
run = do
  check "a corridor run follows a bend"
    (runStep (at (MkCoord 26 5) bent) E == Just N)
  check "a corridor run goes on straight"
    (runStep (at (MkCoord 24 5) quiet) E == Just E)
  check "a corridor run stops at a fork"
    (isNothing (runStep (at (MkCoord 24 5) forked) E))
  check "a run in a room stops at the wall"
    (isNothing (runStep (at (MkCoord 21 3) quiet) E))
  check "a run starts only into an open cell"
    (runStart (at (MkCoord 4 5) quiet) E == Just E
     && isNothing (runStart (at (MkCoord 2 5) quiet) W))
  let watched = updateCurrentLevel
                  (\l => { monsters := [MkMonster 7 Emu (MkCoord 5 5) 2 2 Awake []] } l)
                  (at (MkCoord 4 5) quiet)
  check "a run never walks into a monster the player sees"
    (isNothing (runStart watched E))
  check "standing on food or a door is worth a stop"
    (standsOnInteresting (at (MkCoord 7 5) quiet)
     && standsOnInteresting (at (MkCoord 22 5) quiet)
     && not (standsOnInteresting (at (MkCoord 8 5) quiet)))
  check "a count keeps to 999"
    (addDigit Nothing 4 == 4 && addDigit (Just 12) 3 == 123
     && addDigit (Just 999) 9 == 999)

  c <- newCanvas (the Len 80) (the Len 22)
  let m0 = initModel c quiet
      (mFood, _) = update (RunTo E) m0
  check "Shift-L runs east and stops on the food"
    (mFood.game.player.pos == MkCoord 7 5
     && mFood.replay.commands == [Move E, Move E, Move E])
  let (mDoor, _) = update (RunTo E) (fst (update (Do (Move E)) mFood))
  check "a run stops in the doorway"
    (mDoor.game.player.pos == MkCoord 22 5)
  let (mHall, _) = update (RunTo E) mDoor
  check "a run takes the whole corridor into the next room"
    (mHall.game.player.pos.x >= 29 && mHall.game.player.pos.y == 5)
  let (mWall, _) = update (RunTo W) (initModel c (at (MkCoord 2 5) quiet))
  check "a run into a wall takes no turn and says nothing"
    (mWall.game.turn == 0 && mWall.replay.commands == []
     && length mWall.game.messages == length quiet.messages)
  let (mBent, _) = update (RunTo E) (initModel c (at (MkCoord 22 5) bent))
  check "a run follows the corridor round its bend to the end"
    (mBent.game.player.pos == MkCoord 26 3)

  check "a digit starts a count"
    (isCount 2 (key m0 (press '2')))
  check "5 waits when no count is pending"
    (isWait (key m0 (press '5')))
  let m1 = fst (update (CountDigit 1) m0)
  check "5 extends a pending count"
    (isCount 5 (key m1 (press '5')))
  check "Shift and a direction run"
    (isRun E (key m0 (press 'L')) && isRun SW (key m0 (press 'B')))
  let m10 = fst (update (CountDigit 0) m1)
      (mSearch, _) = update (Do Search) m10
  check "10s searches ten times"
    (mSearch.game.turn == 10
     && mSearch.replay.commands == replicate 10 Search
     && isNothing mSearch.ui.pendingCount)
  let (mMove, _) = update (Do (Move E))
                     (fst (update (CountDigit 9) m0))
  check "a counted move stops on the food"
    (mMove.game.player.pos == MkCoord 7 5)
  let biter = updateCurrentLevel
                (\l => { monsters := [MkMonster 8 Emu (MkCoord 5 5) 50 50 Awake []] } l)
                (at (MkCoord 4 5) quiet)
      (mRest, _) = update (Do Wait)
                     (fst (update (CountDigit 9) (initModel c biter)))
  check "resting stops when a monster comes for the player"
    (mRest.game.turn < 9)
  putStrLn "run tests passed"
