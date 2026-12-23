||| Running and repeated commands.
|||
||| Rogue 5.4.4 lets the player run with Shift and a direction (`L` runs
||| east) and repeat a command with a count typed before it (`20s` searches
||| twenty times).  Both are made here of the ordinary `Move`, `Search` and
||| `Wait` commands, one at a time, so the replay, the RNG and
||| `gameDigest` only ever see those commands.  The decisions below are
||| pure and draw no random numbers.
module LambdaRogue.Core.Run

import Data.List
import Data.Maybe
import LambdaRogue.Core.Bitset
import LambdaRogue.Core.Game
import LambdaRogue.Core.Geometry
import LambdaRogue.Core.Monster
import LambdaRogue.Core.Types

%default covering

||| The most steps one run or repeat takes, as a guard.
public export
repeatLimit : Nat
repeatLimit = 200

||| The largest count the prefix accepts.
public export
countLimit : Nat
countLimit = 999

step1 : Coord -> Dir -> Coord
step1 c d = let v = delta d in MkCoord (c.x + v.x) (c.y + v.y)

back1 : Coord -> Dir -> Coord
back1 c d = let v = delta d in MkCoord (c.x - v.x) (c.y - v.y)

||| Monsters the player sees now: in view and not hidden.
public export
seenMonsters : Game -> List Monster
seenMonsters g =
  filter (\m => getBit m.pos.x m.pos.y g.visible && not (monsterConcealed g m))
         (currentLevel g).monsters

||| A seen monster stands next to the player.
public export
monsterBeside : Game -> Bool
monsterBeside g = any (\m => adjacent m.pos g.player.pos) (seenMonsters g)

||| Did the step just taken give a reason to stop?  A step that took no
||| turn, lost HP, ended the run of the game, changed the level, printed a
||| message other than the `quiet` ones, or brought a new monster into
||| view stops a run or a repeat, as the original stops on anything that
||| interrupts the player.
public export
interrupted : List String -> Game -> Outcome -> Bool
interrupted quiet before out =
  let known = map (.id) (seenMonsters before)
  in not out.turnConsumed
     || isJust out.game.over
     || out.game.player.hp < before.player.hp
     || out.game.depth /= before.depth
     || any (\msg => not (elem msg.key quiet)) out.messages
     || any (\m => not (elem m.id known)) (seenMonsters out.game)
     || monsterBeside out.game

||| The player stands on something worth a look: an item, stairs, a door
||| or a trap the player knows of.  A run stops there.
public export
standsOnInteresting : Game -> Bool
standsOnInteresting g =
  let lvl = currentLevel g
      pos = g.player.pos
  in any (\i => i.location == OnFloor g.depth pos) g.items
     || any (\t => t.pos == pos && t.revealed) lvl.traps
     || (case tileAt lvl.tiles pos of
           Just (Door _) => True
           Just (Stairs _) => True
           _ => False)

passableAt : Level -> Coord -> Bool
passableAt lvl c =
  case tileAt lvl.tiles c of
    Just t => walkable t || t == Door Closed
    Nothing => False

monsterThere : Game -> Coord -> Bool
monsterThere g c = any (\m => m.pos == c) (seenMonsters g)

orthogonal : List Dir
orthogonal = [N, E, S, W]

diagonal : List Dir
diagonal = [NE, SE, SW, NW]

||| The first step of a run: the way the player chose, if it is open and
||| no monster the player sees stands there.
public export
runStart : Game -> Dir -> Maybe Dir
runStart g d =
  let ahead = step1 g.player.pos d
  in if passableAt (currentLevel g) ahead && not (monsterThere g ahead)
        then Just d else Nothing

||| The step a run takes next from where the player stands, heading `d`,
||| or `Nothing` to stop.  In a room the run goes straight until something
||| is in the way.  In a corridor or a doorway it follows a single bend
||| and stops at a fork or a dead end.  It never walks into a monster the
||| player can see, so a run never starts a fight.
public export
runStep : Game -> Dir -> Maybe Dir
runStep g d =
  let lvl = currentLevel g
      pos = g.player.pos
      ahead = step1 pos d
      back = back1 pos d
      open' : Dir -> Bool
      open' e = let c = step1 pos e
                in c /= back && passableAt lvl c && not (monsterThere g c)
      inCorridor = case tileAt lvl.tiles pos of
                     Just Corridor => True
                     Just (Door _) => True
                     _ => False
  in if not inCorridor
        then if passableAt lvl ahead && not (monsterThere g ahead)
                then Just d else Nothing
        else case filter open' orthogonal of
               [e] => Just e
               [] => case filter open' diagonal of
                       [e] => Just e
                       _ => Nothing
               _ => Nothing

||| Commands a count may repeat: moving, searching and resting.
public export
repeatable : Command -> Bool
repeatable (Move _) = True
repeatable Search = True
repeatable Wait = True
repeatable _ = False

||| Messages that do not stop a repeat of this command: an empty search
||| is the point of repeating a search.
public export
quietFor : Command -> List String
quietFor Search = ["search-nothing"]
quietFor _ = []

||| Add a typed digit to a pending count, keeping it within `countLimit`.
public export
addDigit : Maybe Nat -> Nat -> Nat
addDigit pending n =
  min countLimit (fromMaybe 0 pending * 10 + n)
