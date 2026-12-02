||| Passageway membership for effects that reach a whole corridor.
|||
||| Rogue 5.4.4 numbers each connected corridor as one passage room and
||| lets `drain()` affect every monster in the hero's passage.  Doors are
||| part of the numbered component, and secret doors are numbered as
||| well, so the flood fill does not stop at them.
module LambdaRogue.Core.Passage

import Data.Bits
import Data.List
import LambdaRogue.Core.Bitset
import LambdaRogue.Core.Geometry
import LambdaRogue.Core.Types

%default covering

isPassageTile : Tile -> Bool
isPassageTile Corridor = True
isPassageTile (Door _) = True
isPassageTile _ = False

||| Every corridor or door cell reachable from `start` without crossing a
||| room.  Rooms stop the flood fill; the start cell is included when it
||| is itself a passage tile.
public export
passageCells : Level -> Coord -> List Coord
passageCells lvl start =
  let isPassage : Coord -> Bool
      isPassage c = maybe False isPassageTile (tileAt lvl.tiles c)
      go : List Coord -> Bitset -> List Coord -> List Coord
      go [] _ acc = reverse acc
      go (c :: rest) seen acc =
        if getBit c.x c.y seen || not (isPassage c)
           then go rest seen acc
           else let seen' = setBit c.x c.y seen
                    next = map (\d => add c (delta d)) [N, E, S, W]
                in go (next ++ rest) seen' (c :: acc)
  in go [start] empty []
