||| Golden replay fixtures for the deterministic core.
|||
||| Each fixture is a seed, a static command list and the `gameDigest`
||| that the run must produce.  The digest is a regression oracle: any
||| change to map generation, monster AI, item rolls, combat or turn
||| order that alters these runs makes the matching check fail.
|||
||| The command lists were recorded once from a deterministic walk and
||| are plain data, so the fixtures do not depend on the current code
||| to decide what to replay.  Keep the seed and command list unchanged
||| when a digest legitimately changes; then update only the digest with
||| a note in `doc/design.md`.
module GoldenReplayTest

import Data.List
import LambdaRogue.Core.Dungeon
import LambdaRogue.Core.Game
import LambdaRogue.Core.Replay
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

record GoldenFixture where
  constructor MkGoldenFixture
  seed : Bits64
  commands : List Command
  digest : String

||| Ten recorded runs.  The seeds mix small, patterned and high-entropy
||| values, and the command lists cover movement, waiting, searching,
||| picking up and using an item.
fixtures : List GoldenFixture
fixtures =
  [ MkGoldenFixture 0x0000000000000001
      [ Move N, Move NW, Move W, Move SW
      , Move S, Move W, Move SE, Move NE
      , Move NE, Move SE, PickUp, Move N
      , Search, Move E, Move SE, Move SW
      , PickUp, Move NW, Move N, Move SW
      , Move SE, Quaff 1, Move W, Move SW
      , Move N, Search, Move SW, Move SE
      , Move W, Move SW, Move SW, Move W
      , PickUp, PickUp, Move NW, Move NW
      , Move E, Move NE, Search, Move NW
      , Move N, Move N, Move NW, PickUp
      , Move E, Move S, Move SW, Move NW
      , Move SW, Move N, PickUp, Search
      , Move SE
      ]
      "46b0a7f697491d59"
  , MkGoldenFixture 0x0123456789abcdef
      [ Move S, Move SE, Move N, Move SE
      , Move N, Move W, Move W, Move S
      , Move W, Move NE, PickUp, Move N
      , Search, Move NW, Move NW, Move NE
      , PickUp, Move W, Move NE, Move NE
      , Move S, PickUp, Move SE, Move SE
      , Move SE, Search, Move S, Move S
      , Move SE, Move E, Move NE, Move N
      , PickUp, PickUp, Move S, Move NW
      , Move SW, Move SE, Search, Move NW
      , Move SW, Move SE, Move NE, PickUp
      , Move N, Move N, Move NE, Move SW
      , Move SW, Move NE, PickUp, Search
      , Move N, Move S, PickUp, Move SE
      , Move NE, Move SE, Move N, Move SE
      , Move NE, Move SE, Move E, Move SW
      , Search, PickUp, Move NE, PickUp
      , Move NW, Move W, Move NW, Move SE
      ]
      "e6056e8aa75fa7bd"
  , MkGoldenFixture 0x1111222233334444
      [ Move S, Move NW, Move SE, Move S
      , Move N, Move N, Move W, Move NE
      , Move SE, Move NE, PickUp, Move E
      , Search, Move NW, Move E, Move N
      , PickUp, Move NE, Move E, Move W
      , Move S, PickUp, Move NW, Move NE
      , Move W, Search, Move E, Move W
      , Move W, Move S, Move W, Move SE
      , PickUp, PickUp, Move E, Move NE
      , Move NE, Move NW, Search, Move SW
      , Move S, Move E, Move E, PickUp
      , Move E, Move S, Move W, Move W
      , Move NW, Move W, PickUp, Search
      , Move SW, Move S, PickUp, Move SE
      , Move N, Move S, Move N, Move N
      , Move W, Move SE, Move S, Move S
      , Search, PickUp, Move W, PickUp
      , Move SE, Move E, Move W, Move W
      ]
      "08b75d58b69609ae"
  , MkGoldenFixture 0x0f0e0d0c0b0a0908
      [ Move N, Move NW, Move SW, Move SW
      , Move SW, Move N, Move W, Move N
      , Move SW, Move NE, PickUp, Move NW
      , Search, Move NE, Move SW, Move N
      , PickUp, Move W, Move E, Move S
      , Move SW, PickUp, Move W, Move NE
      , Move SW, Search, Move W, Move E
      , Move SE, Move E, Move E, Move NW
      , PickUp, PickUp, Move SE, Move NW
      , Move SE, Move W, Search, Move SE
      , Move S, Move SE, Move SE, PickUp
      , Move E, Move NE, Move NW, Move E
      , Move E, Move W, PickUp, Search
      , Move SE, Move SW, PickUp, Move SE
      , Move NW, Move E, Move NE, Move W
      , Move SW, Move SE, Move W, Move S
      , Search, PickUp, Move N, PickUp
      , Move E, Move N, Move E, Move S
      ]
      "d6980297fe27dc2c"
  , MkGoldenFixture 0xdeadbeefcafebabe
      [ Move SE, Move NE, Move SE, Move E
      , Move W, Move N, Move NE, Move NW
      , Move S, Move S, PickUp, Move NE
      , Search, Move N, Move SE, Move N
      , PickUp, Move NE, Move S, Move SW
      , Move W, PickUp, Move E, Move S
      , Move SW, Search, Move SE, Move NW
      , Move NW, Move SW, Move SW, Move E
      , PickUp, PickUp, Move W, Move SE
      , Move NE, Move NW, Search, Move NE
      , Move SE, Move SW, Move S, PickUp
      , Move W, Move NW, Move S, Move W
      , Move N, Move N, PickUp, Search
      , Move S, Move NW, PickUp, Move N
      , Move E, Move NE, Move SW, Move SE
      , Move NW, Move NE, Move E, Move W
      , Search, PickUp, Move N, PickUp
      , Move S, Move NE, Move S, Move NW
      ]
      "311d08de1832f307"
  , MkGoldenFixture 0x5555555555555555
      [ Move SW, Move W, Move W, Move SW
      , Move NE, Move SW, Move S, Move NW
      , Move SE, Move NW, PickUp, Move SE
      , Search, Move SE, Move W, Move NW
      , PickUp, Move NE, Move SW, Move S
      , Move SW, PickUp, Move N, Move E
      , Move SW, Search, Move SE, Move W
      , Move W, Move SW, Move SE, Move N
      , PickUp, PickUp, Move S, Move N
      , Move SW, Move W, Search, Move N
      , Move SE, Move SE, Move N, PickUp
      , Move SW, Move NW, Move SE, Move W
      , Move W, Move SW, PickUp, Search
      , Move SE, Move SE, PickUp, Move SE
      , Move N, Move W, Move S, Move SW
      , Move S, Move S, Move SE, Move SW
      , Search, PickUp, Move S, PickUp
      , Move S, Move SW, Move NW, Move NE
      ]
      "33f448be83dd53f5"
  , MkGoldenFixture 0xaaaaaaaaaaaaaaaa
      [ Move E, Move E, Move NE, Move NE
      , Move NW, Move NE, Move E, Move SE
      , Move S, Move S, PickUp, Move W
      , Search, Move S, Move SW, Move NE
      , PickUp, Move N, Move E, Move NW
      , Move W, PickUp, Move NW, Move NE
      , Move N, Search, Move SE, Move SW
      , Move N, Move SE, Move N, Move SE
      , PickUp, PickUp, Move NE, Move S
      , Move SW, Move SW, Search, Move S
      , Move SW, Move N, Move W, PickUp
      , Move NE, Move SE, Move S, Move E
      , Move E, Move SW, PickUp, Search
      , Move NE, Move NE, PickUp, Move SW
      , Move NW, Move N, Move SW, Move NW
      , Move N, Move N, Move SW, Move SE
      , Search, PickUp, Move NE, PickUp
      , Move S, Move S, Move S, Move E
      ]
      "07ae1bdf7f5f4cd0"
  , MkGoldenFixture 0x3141592653589793
      [ Move NE, Move N, Move W, Move SE
      , Move S, Move NE, Move S, Move SW
      , Move S, Move NW, PickUp, Move SE
      , Search, Move N, Move W, Move N
      , PickUp, Move NE, Move N, Move S
      , Move S, PickUp, Move SE, Move S
      , Move SW, Search, Move NE, Move SE
      , Move W, Move NE, Move S, Move N
      , PickUp, PickUp, Move NE, Move N
      , Move W, Move NW, Search, Move SE
      , Move NE, Move S, Move NW, PickUp
      , Move W, Move NW, Move SW, Move SE
      , Move W, Move S, PickUp, Search
      , Move S, Move S, PickUp, Move W
      , Move E, Move S, Move NE, Move NW
      , Move SW, Move NW, Move E, Move S
      , Search, PickUp, Move SW, PickUp
      , Move S, Move S, Move NW, Move E
      ]
      "95c66814ef60dbac"
  , MkGoldenFixture 0x2718281828459045
      [ Move NE, Move E, Move NW, Move S
      , Move NE, Move W, Move E, Move W
      , Move W, Move N, PickUp, Move W
      , Search, Move N, Move S, Move N
      , PickUp, Move SE, Move W, Move NW
      , Move SE, PickUp, Move E, Move E
      , Move NE, Search, Move W, Move W
      , Move NE, Move S, Move SW, Move SE
      , PickUp, PickUp, Move S, Move N
      , Move N, Move S, Search, Move N
      , Move NE, Move E, Move E, PickUp
      , Move SW, Move N, Move NE, Move E
      , Move NW, Move SW, PickUp, Search
      , Move S, Move SE, PickUp, Move SW
      , Move N, Move SE, Move W, Move NW
      , Move E, Move N, Move S, Move NE
      , Search, PickUp, Move S, PickUp
      , Move SE, Move NE, Move S, Move S
      ]
      "3be55c9ed226898b"
  , MkGoldenFixture 0xfedcba9876543210
      [ Move SE, Move W, Move NW, Move SE
      , Move N, Move N, Move N, Move W
      , Move NE, Move NE, PickUp, Move N
      , Search, Move NE, Move S, Move W
      , PickUp, Move SE, Move NW, Move E
      , Move NW, PickUp, Move S, Move NE
      , Move E, Search, Move SE, Move W
      , Move S, Move W, Move E, Move SE
      , PickUp, PickUp, Move E, Move S
      , Move SW, Move N, Search, Move SW
      , Move SE, Move NE, Move SW, PickUp
      , Move W, Move E, Move W, Move SE
      , Move S, Move NE, PickUp, Search
      , Move S, Move NW, PickUp, Move W
      , Move W, Move SE, Move NE, Move NE
      , Move S, Move NE, Move SW, Move SE
      , Search, PickUp, Move SE, PickUp
      , Move NE, Move SE, Move S, Move N
      ]
      "357cdf22d79e0a27"

  ]

replayOf : GoldenFixture -> Replay
replayOf f = MkReplay f.seed (reverse f.commands)

runCommands : List Command -> Game -> Game
runCommands cs g = foldl (\gg, c => (step c gg).game) g cs

checkFixture : Nat -> GoldenFixture -> IO ()
checkFixture n f =
  let g = runCommands f.commands (newGame f.seed)
      replay = replayOf f
  in check ("golden replay " ++ show n ++ " (" ++ seedHex f.seed ++ ")")
       (gameDigest g == f.digest
        && gameDigest (runReplay replay) == f.digest
        && replayMatches replay g
        && length f.commands > 0)

public export
run : IO ()
run = do
  traverse_ (uncurry checkFixture) (zip [1 .. length fixtures] fixtures)
  check "the golden fixtures use ten distinct seeds"
    (length (nub (map seed fixtures)) == length fixtures)
  check "the golden fixtures have 16-digit digests"
    (all (\f => length f.digest == 16) fixtures)
  check "a golden replay is stable across runs"
    (all (\f => gameDigest (runReplay (replayOf f))
                   == gameDigest (runReplay (replayOf f))) fixtures)
  putStrLn "golden replay tests passed"
