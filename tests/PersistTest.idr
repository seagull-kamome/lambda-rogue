||| Persistence tests for scores, replays, shared codecs and file IO.
|||
||| These tests use explicit temporary paths for the file cases; the
||| production helpers choose the XDG data directory themselves and are
||| exercised only through `Paths.joinPath` here.
module PersistTest

import Data.Bits
import Data.List
import Data.Maybe
import Data.String
import Data.Vect
import LambdaRogue.App.Catalog
import LambdaRogue.App.Model
import LambdaRogue.Core.Bitset
import LambdaRogue.Core.Dungeon
import LambdaRogue.Core.Game
import LambdaRogue.Core.Geometry
import LambdaRogue.Core.Message
import LambdaRogue.Core.Replay
import LambdaRogue.Core.Rng
import LambdaRogue.Core.Survival
import LambdaRogue.Core.Types
import LambdaRogue.Persist.Codec
import LambdaRogue.Persist.Json
import LambdaRogue.Persist.Paths
import LambdaRogue.Persist.Replay
import LambdaRogue.Persist.Save
import LambdaRogue.Persist.Score
import LambdaRogue.Version
import Language.JSON
import System
import System.File

%default covering

check : String -> Bool -> IO ()
check name ok =
  if ok
     then putStrLn ("ok   " ++ name)
     else do
       putStrLn ("FAIL " ++ name)
       exitFailure

removeIfPresent : String -> IO ()
removeIfPresent path = do
  _ <- removeFile path
  pure ()

replaceField : String -> JSON -> List (String, JSON) -> List (String, JSON)
replaceField name value [] = [(name, value)]
replaceField name value ((key, old) :: rest) =
  if key == name
     then (name, value) :: rest
     else (key, old) :: replaceField name value rest

removeField : String -> List (String, JSON) -> List (String, JSON)
removeField name = filter (\p => fst p /= name)

stripItemHitBonus : JSON -> JSON
stripItemHitBonus (JObject fs) = JObject (removeField "hitBonus" fs)
stripItemHitBonus other = other

stripItemsHitBonus : JSON -> JSON
stripItemsHitBonus (JArray xs) = JArray (map stripItemHitBonus xs)
stripItemsHitBonus other = other

replaceMessageList : JSON -> JSON -> Maybe JSON
replaceMessageList messages (JObject fields) =
  Just (JObject (replaceField "messages" messages fields))
replaceMessageList _ _ = Nothing

replaceGameMessages : JSON -> JSON -> Maybe JSON
replaceGameMessages messages (JObject fields) =
  case lookup "game" fields of
    Just game => case replaceMessageList messages game of
                   Just game' => Just (JObject (replaceField "game" game' fields))
                   Nothing => Nothing
    Nothing => Nothing
replaceGameMessages _ _ = Nothing

withOnlyRooms : List Room -> Game -> Game
withOnlyRooms rooms g =
  { previousRoom := Nothing }
    (updateCurrentLevel (\l => { rooms := rooms } l) g)

sameScore : Score -> Score -> Bool
sameScore a b =
  a.seed == b.seed && a.depth == b.depth && a.level == b.level
  && a.exp == b.exp && a.gold == b.gold && a.turns == b.turns
  && a.result == b.result

scoreWithFields : List (String, JSON) -> Score -> JSON
scoreWithFields edits s =
  case scoreToJSON s of
    JObject fields =>
      JObject (foldl (\fs, e => replaceField (fst e) (snd e) fs) fields edits)
    other => other

scoreWithField : String -> JSON -> Score -> JSON
scoreWithField name value s = scoreWithFields [(name, value)] s

scoreWon : Score
scoreWon = MkScore 0x0123456789abcdef 7 5 123 87 1240 Won

scoreDead : Score
scoreDead = MkScore 0xdeadbeefcafebabe 3 2 10 5 99 (Dead (KilledBy Dragon))

allStatusKinds : List StatusKind
allStatusKinds =
  [ Confused, Blinded, Hasted, SeeInvisible, DetectMonsters, DetectFood
  , DetectMagic, Invisible, Poisoned, Held, Slowed, Paralyzed, Scared
  , Sleeping, Hallucinating, Levitated, ConfuseNext, Mimicking, Fainted
  , Cancelled
  ]

allMonsterStates : List MonsterState
allMonsterStates = [Asleep, Awake, Chasing, Fleeing]

allMonsterKinds : List MonsterKind
allMonsterKinds =
  [ Aquator, Bat, Centaur, Dragon, Emu, VenusFlytrap, Griffin
  , Hobgoblin, IceMonster, Jabberwock, Kestrel, Leprechaun, Medusa
  , Nymph, Orc, Phantom, Quagga, Rattlesnake, Snake, Troll
  , BlackUnicorn, Vampire, Wraith, Xeroc, Yeti, Zombie
  ]

allTrapKinds : List TrapKind
allTrapKinds =
  [ TrapDoor, ArrowTrap, Sleep, Bear, Teleport, DartTrap, Rust, Mysterious ]

allMessageKinds : List MessageKind
allMessageKinds = [CombatMsg, ItemMsg, SystemMsg, WarningMsg, StoryMsg]

allTiles : List Tile
allTiles =
  [ Rock, Floor, Corridor
  , Door Open, Door Closed, Door Secret, Door Locked
  , Stairs Up, Stairs Down
  ]

allDirs : List Dir
allDirs = [N, NE, E, SE, S, SW, W, NW]

replaySeed : Bits64
replaySeed = 0x0123456789abcdef

replayCommandsList : List Command
replayCommandsList =
  [ Move N, Move NE, Move E, Move SE, Move S, Move SW, Move W, Move NW
  , Wait, Search, PickUp
  , Quaff 1, Read 2, Eat 3, Wield 4, Wear 5, PutOnRing 6, TakeOff 7, Drop 8
  , Throw 9 SE, Zap 10 NW, Descend, Ascend
  ]

replayRecord : Replay
replayRecord = MkReplay replaySeed (reverse replayCommandsList)

||| A new game with the starting kit taken away, as games began before
||| the kit: the item tests below build their own packs on it.
withoutKit : Game -> Game
withoutKit g =
  { items := filter (\i => i.location /= InPack) g.items
  , foundItems := []
  , knownKinds := []
  , player := { inventory := [], wielded := Nothing, worn := Nothing
              , armor := 10, weaponDice := 1, weaponSides := 4
              , weaponBonus := 0, weaponHitBonus := 0 } g.player
  } g

public export
run : IO ()
run = do
  check "joinPath adds a slash"
    (joinPath "/data" "settings.json" == "/data/settings.json")
  check "joinPath keeps an existing slash"
    (joinPath "/data/" "settings.json" == "/data/settings.json")

  check "seedFromHex parses a 16-digit seed"
    (seedFromHex "0123456789abcdef" == Just 0x0123456789abcdef)
  check "seedFromHex round-trips seedHex"
    (seedFromHex (seedHex 0xdeadbeefcafebabe) == Just 0xdeadbeefcafebabe)
  check "seedFromHex rejects short input"
    (isNothing (seedFromHex "0123456789abcde"))
  check "seedFromHex rejects long input"
    (isNothing (seedFromHex "0123456789abcdef0"))
  check "seedFromHex rejects uppercase digits"
    (isNothing (seedFromHex "0123456789ABCDEF"))
  check "seedFromHex rejects non-hex digits"
    (isNothing (seedFromHex "g123456789abcdef"))

  check "asInt32 accepts an integral JSON number"
    (asInt32 (JNumber 42) == Just 42)
  check "asInt32 rejects a fractional JSON number"
    (isNothing (asInt32 (JNumber 1.5)))
  check "asBool rejects a JSON string"
    (isNothing (asBool (JString "true")))
  check "field finds a named member"
    (field "x" (JObject [("x", JNumber 1)]) == Just (JNumber 1))
  check "arrayOf rejects a non-array"
    (isNothing (arrayOf asInt32 (JNumber 1)))
  check "arrayOf validates every element"
    (arrayOf asInt32 (JArray [JNumber 1, JNumber 2]) == Just [1, 2])

  check "coordinates round-trip through JSON"
    (coordFromJSON (coordToJSON (MkCoord 7 9)) == Just (MkCoord 7 9))
  check "a coordinate without y is rejected"
    (isNothing (coordFromJSON (JObject [("x", JNumber 1)])))
  check "all directions round-trip"
    (all (\d => dirFromText (dirText d) == Just d) allDirs)
  check "all status kinds round-trip"
    (all (\k => statusKindFromText (statusKindText k) == Just k)
         allStatusKinds)
  check "a status round-trips through JSON"
    (statusFromJSON (statusToJSON (MkStatus Confused 3))
       == Just (MkStatus Confused 3))
  check "an unknown status is rejected"
    (isNothing (statusKindFromText "dancing"))
  check "all monster states round-trip"
    (all (\s => monsterStateFromText (monsterStateText s) == Just s)
         allMonsterStates)
  check "all monster kinds round-trip"
    (all (\k => monsterKindFromText (monsterKindText k) == Just k)
         allMonsterKinds)
  check "an unknown monster is rejected"
    (isNothing (monsterKindFromText "goblin"))
  check "all item kinds round-trip"
    (not (null allItemKinds)
     && all (\k => itemKindFromText (itemKindText k) == Just k) allItemKinds)
  check "food keeps its stable persistence names"
    (itemKindText (Food FoodRation) == "food ration"
     && itemKindText (Food SlimeMold) == "slime mold")
  check "food display labels are separate from persistence names"
    (itemDisplayLabel (Food FoodRation) == "some food"
     && itemDisplayLabel (Food SlimeMold) == "slime-mold")
  check "an unknown item is rejected"
    (isNothing (itemKindFromText "wand of fireworks"))
  check "all trap kinds round-trip"
    (all (\k => trapKindFromText (trapKindText k) == Just k) allTrapKinds)
  check "an unknown trap is rejected"
    (isNothing (trapKindFromText "pit"))
  check "all message kinds round-trip"
    (all (\k => messageKindFromText (messageKindText k) == Just k)
         allMessageKinds)
  check "an unknown message kind is rejected"
    (isNothing (messageKindFromText "chat"))
  check "all tiles round-trip"
    (all (\t => tileFromText (tileText t) == Just t) allTiles)
  check "an unknown tile is rejected"
    (isNothing (tileFromText '?'))
  check "all death causes round-trip"
    (all (\c => deathCauseFromJSON (deathCauseToJSON c) == Just c)
         (the (List DeathCause)
              [ KilledBy Dragon, KilledByTrap Bear, Starved, Drained
              , OtherDeath "fell into a pit"
              ]))
  check "a won result round-trips"
    (gameOverFromJSON (gameOverToJSON Won) == Just Won)
  check "a dead result round-trips"
    (gameOverFromJSON (gameOverToJSON (Dead Starved))
       == Just (Dead Starved))
  check "an unknown result is rejected"
    (isNothing (gameOverFromJSON (JObject [("result", JString "draw")])))

  let zeroBitsetHex : String
      zeroBitsetHex = concat (the (List String)
                                   (replicate 28 "0000000000000000"))
      oneBitsetHex : String
      oneBitsetHex = "0000000000000001"
                     ++ concat (the (List String)
                                     (replicate 27 "0000000000000000"))
  check "fromHex parses 28 zero words"
    (fromHex zeroBitsetHex == Just (the Bitset (replicate 28 0)))
  check "fromHex parses the low bit of the first word"
    (fromHex oneBitsetHex == Just (the Bitset (1 :: replicate 27 0)))
  check "fromHex rejects a short string"
    (isNothing (fromHex "00"))
  check "fromHex rejects a long string"
    (isNothing (fromHex (zeroBitsetHex ++ "0")))
  check "fromHex rejects uppercase digits"
    (isNothing (fromHex ("000000000000000A"
                         ++ concat (the (List String)
                                         (replicate 27 "0000000000000000")))))

  check "a score round-trips through JSON"
    (case scoreFromJSON (scoreToJSON scoreWon) of
       Just s => sameScore s scoreWon
       Nothing => False)
  check "a dead score keeps its cause"
    (case scoreFromJSON (scoreToJSON scoreDead) of
       Just s => sameScore s scoreDead
       Nothing => False)
  check "a score line round-trips"
    (case scoreFromLine (scoreToLine scoreWon) of
       Just s => sameScore s scoreWon
       Nothing => False)
  check "a score line names its schema"
    (isInfixOf (unpack scoreSchema) (unpack (scoreToLine scoreWon)))
  check "a dead score line records the cause"
    (isInfixOf (unpack "\"cause\"") (unpack (scoreToLine scoreDead))
     && isInfixOf (unpack "dragon") (unpack (scoreToLine scoreDead)))
  check "a score line without fields is rejected"
    (isNothing (scoreFromLine "{\"schema\":\"lambda-rogue.score.v1\"}"))
  check "a non-JSON score line is rejected"
    (isNothing (scoreFromLine "not json"))
  let wrongScoreSchema : JSON
      wrongScoreSchema =
        JObject
          [ ("schema", JString "lambda-rogue.score.v2")
          , ("seed", JString "0000000000000000")
          , ("depth", JNumber 1)
          , ("level", JNumber 1)
          , ("exp", JNumber 0)
          , ("gold", JNumber 0)
          , ("turns", JNumber 0)
          , ("result", gameOverToJSON Won)
          ]
  check "an unknown score schema is rejected"
    (isNothing (scoreFromJSON wrongScoreSchema))
  check "a score with depth outside 1..26 is rejected"
    (all (\v => isNothing (scoreFromJSON
                             (scoreWithField "depth" v scoreWon)))
         (the (List JSON) [JNumber (-1), JNumber 0, JNumber 27]))
  check "a score with level outside 1..21 is rejected"
    (all (\v => isNothing (scoreFromJSON
                             (scoreWithField "level" v scoreWon)))
         (the (List JSON) [JNumber (-1), JNumber 0, JNumber 22]))
  check "a score with negative exp, gold or turns is rejected"
    (all (\p => isNothing (scoreFromJSON
                             (scoreWithField (fst p) (snd p) scoreWon)))
         (the (List (String, JSON))
              [("exp", JNumber (-1)), ("gold", JNumber (-1))
              , ("turns", JNumber (-1))]))
  check "a score accepts the depth and level bounds and zero counters"
    (case scoreFromJSON (scoreWithFields
          [ ("depth", JNumber 26), ("level", JNumber 21)
          , ("exp", JNumber 0), ("gold", JNumber 0), ("turns", JNumber 0) ]
          scoreWon) of
       Just s => s.depth == 26 && s.level == 21 && s.exp == 0
                 && s.gold == 0 && s.turns == 0
       Nothing => False)
  check "scoresFromText skips an out-of-range score line"
    (map (\s => s.seed)
      (scoresFromText (scoreToLine scoreWon ++ "\n"
                       ++ show (scoreWithField "depth" (JNumber 0) scoreDead)
                       ++ "\n" ++ scoreToLine scoreDead ++ "\n"))
     == [scoreWon.seed, scoreDead.seed])
  check "scoresFromText skips blank and damaged lines"
    (map (\s => s.seed)
         (scoresFromText (scoreToLine scoreWon ++ "\nnot-json\n\n"
                          ++ scoreToLine scoreDead ++ "\n"))
       == [scoreWon.seed, scoreDead.seed])

  let scorePath : String
      scorePath = "/tmp/opencode/lambda-rogue-persist-scores.jsonl"
  removeIfPresent scorePath
  wroteWon <- appendScoreAt scorePath scoreWon
  wroteDead <- appendScoreAt scorePath scoreDead
  loadedScores <- loadScoresAt scorePath
  check "score append writes and loads highest first"
    (wroteWon && wroteDead
     && map (\s => s.seed) loadedScores == [scoreWon.seed, scoreDead.seed])
  _ <- writeFile scorePath
         (scoreToLine scoreWon ++ "\n{broken}\n" ++ scoreToLine scoreDead
          ++ "\n")
  loadedMixed <- loadScoresAt scorePath
  check "a damaged line in a score file is skipped"
    (map (\s => s.seed) loadedMixed == [scoreWon.seed, scoreDead.seed])
  let ranked : List Score
      ranked = [MkScore (cast i) 1 1 0 i 0 Won | i <- range 1 12]
  _ <- writeFile scorePath
         (concatMap (\s => scoreToLine s ++ "\n") ranked)
  rankedLoaded <- loadScoresAt scorePath
  check "a score file keeps only the best ten runs"
    (length rankedLoaded == 10
     && map (\s => s.gold) rankedLoaded
          == [12, 11, 10, 9, 8, 7, 6, 5, 4, 3])
  let tied : List Score
      tied = [MkScore 1 1 1 0 50 0 Won, MkScore 2 1 1 0 50 0 Won]
  check "topScores keeps the arrival order on equal ranks"
    (map (\s => s.seed) (topScores 10 tied) == [1, 2])
  removeIfPresent scorePath
  removeIfPresent "/tmp/opencode/lambda-rogue-persist-missing-scores.jsonl"
  missingScores <- loadScoresAt
                     "/tmp/opencode/lambda-rogue-persist-missing-scores.jsonl"
  check "a missing score file loads as an empty history"
    (null missingScores)

  check "a replay round-trips through JSON"
    (case replayFromJSON (replayToJSON replayRecord) of
       Just r => r.seed == replaySeed
                 && replayCommands r == replayCommandsList
       Nothing => False)
  check "a replay round-trips through text"
    (case replayFromText (replayToText replayRecord) of
       Just r => replayCommands r == replayCommandsList
       Nothing => False)
  check "replay output names its schema"
    (isInfixOf (unpack replayFileSchema) (unpack (replayToText replayRecord)))
  check "replay output names the game version"
    (isInfixOf (unpack version) (unpack (replayToText replayRecord)))
  let wrongReplaySchema : JSON
      wrongReplaySchema =
        JObject [("schema", JString "lambda-rogue.replay.v2")]
  check "an unknown replay schema is rejected"
    (isNothing (replayFromJSON wrongReplaySchema))
  let wrongReplayVersion : JSON
      wrongReplayVersion =
        JObject
          [ ("schema", JString replayFileSchema)
          , ("gameVersion", JString "9.9.9")
          , ("seed", JString "0123456789abcdef")
          , ("commands", JArray [])
          ]
  check "a replay from another game version is rejected"
    (isNothing (replayFromJSON wrongReplayVersion))
  let unknownReplayCommand : JSON
      unknownReplayCommand =
        JObject
          [ ("schema", JString replayFileSchema)
          , ("gameVersion", JString version)
          , ("seed", JString "0123456789abcdef")
          , ("commands", JArray [JObject [("type", JString "Teleport")]])
          ]
  check "an unknown replay command is rejected"
    (isNothing (replayFromJSON unknownReplayCommand))
  let badReplayDirection : JSON
      badReplayDirection =
        JObject
          [ ("schema", JString replayFileSchema)
          , ("gameVersion", JString version)
          , ("seed", JString "0123456789abcdef")
          , ("commands", JArray
              [JObject [("type", JString "Move"), ("dir", JString "X")]])
          ]
  check "an invalid replay direction is rejected"
    (isNothing (replayFromJSON badReplayDirection))
  check "replay file names include the seed and timestamp"
    (replayFileName replayRecord 1700000000
       == "0123456789abcdef-1700000000.replay.json")

  let replayPath : String
      replayPath = "/tmp/opencode/lambda-rogue-persist-test.replay.json"
  removeIfPresent replayPath
  savedReplay <- saveReplayAt replayPath replayRecord
  loadedReplay <- loadReplayAt replayPath
  check "replay save and load round-trip"
    (savedReplay
     && (case loadedReplay of
           Just r => r.seed == replaySeed
                     && replayCommands r == replayCommandsList
           Nothing => False))
  _ <- writeFile replayPath "{not a replay"
  brokenReplay <- loadReplayAt replayPath
  check "a malformed replay file loads as Nothing"
    (isNothing brokenReplay)
  removeIfPresent replayPath
  removeIfPresent "/tmp/opencode/lambda-rogue-persist-missing.replay.json"
  missingReplay <- loadReplayAt
                     "/tmp/opencode/lambda-rogue-persist-missing.replay.json"
  check "a missing replay file loads as Nothing"
    (isNothing missingReplay)

  let g0Kit = newGame 42
      g0 = withoutKit g0Kit
      g0Digest = gameDigest g0
      stamp = "2026-11-04T12:00:00Z"
  let quiverId : Bits32
      quiverId = g0.nextItemId
      quiverGame : Item -> Game
      quiverGame it =
        { items := it :: g0.items
        , nextItemId := quiverId + 1
        , foundItems := [quiverId]
        , player := { inventory := [quiverId] } g0.player
        } g0
      quiverOk : Item -> Bool
      quiverOk it =
        case saveFromJSON (saveToJSON Manual "2026-11-04T12:00:00Z"
                                       (quiverGame it)) of
          Just saved => gameDigest saved.game == gameDigest (quiverGame it)
          Nothing => False
  check "a save with a stack of 30 arrows round-trips"
    (quiverOk ({ count := 30 } (newItem quiverId (Weapon Arrow) InPack)))
  check "a save with two daggers in one item is rejected"
    (not (quiverOk ({ count := 2 } (newItem quiverId (Weapon Dagger) InPack))))
  check "a new game with the starting kit round-trips"
    (case saveFromJSON (saveToJSON Manual "2026-11-04T12:00:00Z" g0Kit) of
       Just saved => gameDigest saved.game == gameDigest g0Kit
       Nothing => False)
  check "a save names its schema, kind and version"
    (case saveToJSON Manual stamp g0 of
       JObject fields =>
         field "schema" (JObject fields) == Just (JString saveFileSchema)
         && field "kind" (JObject fields) == Just (JString "manual")
         && field "gameVersion" (JObject fields) == Just (JString version)
         && field "savedAt" (JObject fields) == Just (JString stamp)
       _ => False)
  check "a manual save round-trips through JSON"
    (case saveFromJSON (saveToJSON Manual stamp g0) of
       Just saved => saved.kind == Manual && saved.savedAt == stamp
                     && gameDigest saved.game == g0Digest
       Nothing => False)
  let heldBase = newGame 43
      heldMonster : Monster
      heldMonster =
        MkMonster heldBase.nextMonsterId VenusFlytrap
                  (fromMaybe (MkCoord 0 0)
                    (currentLevel heldBase).downStairs)
                  8 8 Asleep []
      gHeld : Game
      gHeld =
        { flytrapHold := True
        , nextMonsterId := heldMonster.id + 1
        } (updateCurrentLevel
             (\l => { monsters := heldMonster :: l.monsters } l)
             heldBase)
  check "a save keeps a venus flytrap hold"
    (case saveFromJSON (saveToJSON Manual stamp gHeld) of
       Just saved => saved.game.flytrapHold
       Nothing => False)
  let gHeldNowhere = { flytrapHold := True } (newGame 43)
  check "a save with a hold but no venus flytrap is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp gHeldNowhere)))
  let gVfHits = { vfHits := 3 } (newGame 43)
  check "a save with flytrap hit history and no flytrap round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp gVfHits)))
  let noFoodOverDepth : Game
      noFoodOverDepth = { noFood := 2 } (newGame 42)
  check "a save with more foodless levels than its depth is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp noFoodOverDepth)))
  let noFoodAtDepth : Game
      noFoodAtDepth = { noFood := 1 } (newGame 42)
  check "a save with a foodless level count equal to its depth round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp noFoodAtDepth)))
  let gProom = case (currentLevel g0).rooms of
                 (r :: _) => { previousRoom := Just r } g0
                 [] => g0
  check "a save keeps the room just left"
    (case saveFromJSON (saveToJSON Manual stamp gProom) of
       Just saved => saved.game.previousRoom == gProom.previousRoom
       Nothing => False)
  check "an autosave round-trips through text"
    (case saveFromText (saveToText Autosave stamp g0) of
       Just saved => saved.kind == Autosave
                     && gameDigest saved.game == g0Digest
       Nothing => False)
  let played : Game
      played = foldl (\g, cmd => (step cmd g).game) g0
                    (the (List Command)
                         [Wait, Move N, Move S, Wait, Search, PickUp])
  check "a played game round-trips through a save"
    (case saveFromJSON (saveToJSON Manual stamp played) of
       Just saved => gameDigest saved.game == gameDigest played
       Nothing => False)
  let gStarving : Game
      gStarving = { player := ({ hunger := -1 } g0.player) } g0
      gFatal : Game
      gFatal = { player := ({ hunger := starvingDeathAt } g0.player) } g0
  check "a starving save round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp gStarving)))
  check "a save at the starvation limit is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp gFatal)))
  let wrongSaveSchema : JSON
      wrongSaveSchema =
        JObject [ ("schema", JString "lambda-rogue.save.v2")
                , ("kind", JString "manual")
                , ("gameVersion", JString version)
                , ("savedAt", JString stamp)
                , ("game", gameToJSON g0)
                ]
  check "an unknown save schema is rejected"
    (isNothing (saveFromJSON wrongSaveSchema))
  let wrongSaveVersion : JSON
      wrongSaveVersion =
        JObject [ ("schema", JString saveFileSchema)
                , ("kind", JString "manual")
                , ("gameVersion", JString "9.9.9")
                , ("savedAt", JString stamp)
                , ("game", gameToJSON g0)
                ]
  check "a save from another game version is rejected"
    (isNothing (saveFromJSON wrongSaveVersion))
  let badNextId : JSON
      badNextId =
        case gameToJSON g0 of
          JObject gs =>
            JObject (("nextItemId", JNumber 0)
                     :: filter (\p => fst p /= "nextItemId") gs)
          _ => JNull
      badCounterSave : JSON
      badCounterSave =
        JObject [ ("schema", JString saveFileSchema)
                , ("kind", JString "manual")
                , ("gameVersion", JString version)
                , ("savedAt", JString stamp)
                , ("game", badNextId)
                ]
  check "a save with an invalid item counter is rejected"
    (isNothing (saveFromJSON badCounterSave))
  let badInventory : JSON
      badInventory =
        case gameToJSON g0 of
          JObject gs =>
            JObject (map (\p => if fst p == "player"
                                   then (fst p, case snd p of
                                                  JObject ps =>
                                                    JObject
                                                      (("inventory",
                                                         JArray [JNumber 999])
                                                       :: filter
                                                            (\q => fst q /= "inventory")
                                                            ps)
                                                  _ => snd p)
                                   else p) gs)
          _ => JNull
      badInventorySave : JSON
      badInventorySave =
        JObject [ ("schema", JString saveFileSchema)
                , ("kind", JString "manual")
                , ("gameVersion", JString version)
                , ("savedAt", JString stamp)
                , ("game", badInventory)
                ]
  check "a save with a missing inventory item is rejected"
    (isNothing (saveFromJSON badInventorySave))
  let equippedId : Bits32
      equippedId = g0.nextItemId
      equippedGame : Game
      equippedGame =
        { items := newItem equippedId (Weapon Dagger) InPack :: g0.items
        , nextItemId := equippedId + 1
        , foundItems := [equippedId]
        , player := { inventory := [equippedId]
                    , wielded := Just equippedId
                    , weaponDice := 1, weaponSides := 6, weaponBonus := 0
                    } g0.player
        } g0
  check "a save with an equipped pack item round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp equippedGame)))
  let equippedNotHeld : Game
      equippedNotHeld =
        { player := { inventory := [] } equippedGame.player } equippedGame
  check "a save with an equipped item outside the inventory is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp equippedNotHeld)))
  let inPackId : Bits32
      inPackId = g0.nextItemId
      inPackItem : Item
      inPackItem = newItem inPackId (Potion PotionHealing) InPack
      orphanPack : Game
      orphanPack =
        { items := inPackItem :: g0.items
        , nextItemId := inPackId + 1
        , foundItems := [inPackId]
        } g0
  check "a save with a pack item outside the inventory is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp orphanPack)))
  let heldPack : Game
      heldPack =
        { items := inPackItem :: g0.items
        , nextItemId := inPackId + 1
        , foundItems := [inPackId]
        , player := { inventory := [inPackId] } g0.player
        } g0
  check "a save with a valid pack item in the inventory round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp heldPack)))
  let missingFound : Game
      missingFound = { foundItems := [] } heldPack
  check "a save with a pack item missing from found items is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp missingFound)))
  let staleFound : Game
      staleFound = { foundItems := 0 :: heldPack.foundItems } heldPack
  check "a save with a found item no longer in the pack round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp staleFound)))
  let chargedPotionId : Bits32
      chargedPotionId = g0.nextItemId
      chargedPotion : Item
      chargedPotion =
        MkItem chargedPotionId (Potion PotionHealing) InPack 1 0 False 2 False 0
      chargedPotionGame : Game
      chargedPotionGame =
        { items := chargedPotion :: g0.items
        , nextItemId := chargedPotionId + 1
        , foundItems := [chargedPotionId]
        , player := { inventory := [chargedPotionId] } g0.player
        } g0
  check "a save with charges on a non-wand is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp chargedPotionGame)))
  let lightOverId : Bits32
      lightOverId = g0.nextItemId
      lightOver : Game
      lightOver =
        { items := MkItem lightOverId (Wand WandLight) InPack 1 0 False 20
                          False 0 :: g0.items
        , nextItemId := lightOverId + 1
        , foundItems := [lightOverId]
        , player := { inventory := [lightOverId] } g0.player
        } g0
  check "a save with a light wand above its maximum charges is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp lightOver)))
  let lightMax : Game
      lightMax =
        { items := MkItem lightOverId (Wand WandLight) InPack 1 0 False 19
                          False 0 :: g0.items
        , nextItemId := lightOverId + 1
        , foundItems := [lightOverId]
        , player := { inventory := [lightOverId] } g0.player
        } g0
  check "a save with a light wand at its maximum charges round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp lightMax)))
  let wandOverId : Bits32
      wandOverId = g0.nextItemId
      wandOver : Game
      wandOver =
        { items := MkItem wandOverId (Wand WandMagicMissile) InPack 1 0 False 8
                          False 0 :: g0.items
        , nextItemId := wandOverId + 1
        , foundItems := [wandOverId]
        , player := { inventory := [wandOverId] } g0.player
        } g0
  check "a save with a wand above its maximum charges is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp wandOver)))
  let wandMax : Game
      wandMax =
        { items := MkItem wandOverId (Wand WandMagicMissile) InPack 1 0 False 7
                          False 0 :: g0.items
        , nextItemId := wandOverId + 1
        , foundItems := [wandOverId]
        , player := { inventory := [wandOverId] } g0.player
        } g0
  check "a save with a wand at its maximum charges round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp wandMax)))
  let enchantedPotionId : Bits32
      enchantedPotionId = g0.nextItemId
      enchantedPotion : Item
      enchantedPotion =
        MkItem enchantedPotionId (Potion PotionHealing) InPack 1 3 False 0 False 0
      enchantedPotionGame : Game
      enchantedPotionGame =
        { items := enchantedPotion :: g0.items
        , nextItemId := enchantedPotionId + 1
        , foundItems := [enchantedPotionId]
        , player := { inventory := [enchantedPotionId] } g0.player
        } g0
  check "a save with enchantment on a non-equipment item is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp enchantedPotionGame)))
  let cursedPotionId : Bits32
      cursedPotionId = g0.nextItemId
      cursedPotionGame : Game
      cursedPotionGame =
        { items := MkItem cursedPotionId (Potion PotionHealing) InPack 1 0
                          True 0 False 0 :: g0.items
        , nextItemId := cursedPotionId + 1
        , foundItems := [cursedPotionId]
        , player := { inventory := [cursedPotionId] } g0.player
        } g0
  check "a save with a cursed non-equipment item is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp cursedPotionGame)))
  let protectedPotionId : Bits32
      protectedPotionId = g0.nextItemId
      protectedPotionGame : Game
      protectedPotionGame =
        { items := MkItem protectedPotionId (Potion PotionHealing) InPack 1 0
                          False 0 True 0 :: g0.items
        , nextItemId := protectedPotionId + 1
        , foundItems := [protectedPotionId]
        , player := { inventory := [protectedPotionId] } g0.player
        } g0
  check "a save with a protected non-armor item is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp protectedPotionGame)))
  let cursedWeaponId : Bits32
      cursedWeaponId = g0.nextItemId
      cursedWeaponGame : Game
      cursedWeaponGame =
        { items := MkItem cursedWeaponId (Weapon Dagger) InPack 1 (-1)
                          True 0 False (-1) :: g0.items
        , nextItemId := cursedWeaponId + 1
        , foundItems := [cursedWeaponId]
        , player := { inventory := [cursedWeaponId] } g0.player
        } g0
  check "a save with a cursed weapon round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp cursedWeaponGame)))
  let protectedArmorId : Bits32
      protectedArmorId = g0.nextItemId
      protectedArmorGame : Game
      protectedArmorGame =
        { items := MkItem protectedArmorId (Armor LeatherArmor) InPack 1 0
                          False 0 True 0 :: g0.items
        , nextItemId := protectedArmorId + 1
        , foundItems := [protectedArmorId]
        , player := { inventory := [protectedArmorId] } g0.player
        } g0
  check "a save with protected armor round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp protectedArmorGame)))
  let zeroProtectionId : Bits32
      zeroProtectionId = g0.nextItemId
      zeroProtectionGame : Game
      zeroProtectionGame =
        { items := MkItem zeroProtectionId (Ring RingProtection) InPack 1 0
                          False 0 False 0 :: g0.items
        , nextItemId := zeroProtectionId + 1
        , foundItems := [zeroProtectionId]
        , player := { inventory := [zeroProtectionId] } g0.player
        } g0
  check "a save with a zero-enchant stat ring is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp zeroProtectionGame)))
  let enchantedTeleportId : Bits32
      enchantedTeleportId = g0.nextItemId
      enchantedTeleportGame : Game
      enchantedTeleportGame =
        { items := MkItem enchantedTeleportId (Ring RingTeleportation) InPack 1 1
                          True 0 False 0 :: g0.items
        , nextItemId := enchantedTeleportId + 1
        , foundItems := [enchantedTeleportId]
        , player := { inventory := [enchantedTeleportId] } g0.player
        } g0
  check "a save with an enchanted fixed ring is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp enchantedTeleportGame)))
  let cursedProtectionId : Bits32
      cursedProtectionId = g0.nextItemId
      cursedProtectionGame : Game
      cursedProtectionGame =
        { items := MkItem cursedProtectionId (Ring RingProtection) InPack 1 (-1)
                          True 0 False 0 :: g0.items
        , nextItemId := cursedProtectionId + 1
        , foundItems := [cursedProtectionId]
        , player := { inventory := [cursedProtectionId] } g0.player
        } g0
  check "a save with a cursed stat ring round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp cursedProtectionGame)))
  let plainTeleportId : Bits32
      plainTeleportId = g0.nextItemId
      plainTeleportGame : Game
      plainTeleportGame =
        { items := MkItem plainTeleportId (Ring RingTeleportation) InPack 1 0
                          True 0 False 0 :: g0.items
        , nextItemId := plainTeleportId + 1
        , foundItems := [plainTeleportId]
        , player := { inventory := [plainTeleportId] } g0.player
        } g0
  check "a save with an unenchanted fixed ring round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp plainTeleportGame)))
  let deepCursedWeaponId : Bits32
      deepCursedWeaponId = g0.nextItemId
      deepCursedWeaponGame : Game
      deepCursedWeaponGame =
        { items := MkItem deepCursedWeaponId (Weapon Dagger) InPack 1 (-4)
                          True 0 False (-4) :: g0.items
        , nextItemId := deepCursedWeaponId + 1
        , foundItems := [deepCursedWeaponId]
        , player := { inventory := [deepCursedWeaponId] } g0.player
        } g0
  check "a save with a weapon enchantment below -3 is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp deepCursedWeaponGame)))
  let weakHitWeaponId : Bits32
      weakHitWeaponId = g0.nextItemId
      weakHitWeaponGame : Game
      weakHitWeaponGame =
        { items := MkItem weakHitWeaponId (Weapon Dagger) InPack 1 0
                          True 0 False (-4) :: g0.items
        , nextItemId := weakHitWeaponId + 1
        , foundItems := [weakHitWeaponId]
        , player := { inventory := [weakHitWeaponId] } g0.player
        } g0
  check "a save with a weapon hit bonus below -3 is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp weakHitWeaponGame)))
  let floorCursedWeaponId : Bits32
      floorCursedWeaponId = g0.nextItemId
      floorCursedWeaponGame : Game
      floorCursedWeaponGame =
        { items := MkItem floorCursedWeaponId (Weapon Dagger) InPack 1 (-3)
                          True 0 False (-3) :: g0.items
        , nextItemId := floorCursedWeaponId + 1
        , foundItems := [floorCursedWeaponId]
        , player := { inventory := [floorCursedWeaponId] } g0.player
        } g0
  check "a save with a weapon at -3 enchantment round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp floorCursedWeaponGame)))
  let splitWeaponId : Bits32
      splitWeaponId = g0.nextItemId
      splitWeaponGame : Game
      splitWeaponGame =
        { items := MkItem splitWeaponId (Weapon Dagger) InPack 1 2
                          False 0 False (-3) :: g0.items
        , nextItemId := splitWeaponId + 1
        , foundItems := [splitWeaponId]
        , player := { inventory := [splitWeaponId] } g0.player
        } g0
  check "a save with a raised weapon enchantment and -3 hit bonus round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp splitWeaponGame)))
  let cursedBlessedRingId : Bits32
      cursedBlessedRingId = g0.nextItemId
      cursedBlessedRingGame : Game
      cursedBlessedRingGame =
        { items := MkItem cursedBlessedRingId (Ring RingProtection) InPack 1 1
                          True 0 False 0 :: g0.items
        , nextItemId := cursedBlessedRingId + 1
        , foundItems := [cursedBlessedRingId]
        , player := { inventory := [cursedBlessedRingId] } g0.player
        } g0
  check "a save with a cursed positively enchanted ring is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp cursedBlessedRingGame)))
  let cursedPlainRingId : Bits32
      cursedPlainRingId = g0.nextItemId
      cursedPlainRingGame : Game
      cursedPlainRingGame =
        { items := MkItem cursedPlainRingId (Ring RingStealth) InPack 1 0
                          True 0 False 0 :: g0.items
        , nextItemId := cursedPlainRingId + 1
        , foundItems := [cursedPlainRingId]
        , player := { inventory := [cursedPlainRingId] } g0.player
        } g0
  check "a save with a cursed plain ring is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp cursedPlainRingGame)))
  let blessedRingId : Bits32
      blessedRingId = g0.nextItemId
      blessedRingGame : Game
      blessedRingGame =
        { items := MkItem blessedRingId (Ring RingDexterity) InPack 1 2
                          False 0 False 0 :: g0.items
        , nextItemId := blessedRingId + 1
        , foundItems := [blessedRingId]
        , player := { inventory := [blessedRingId] } g0.player
        } g0
  check "a save with an uncursed positively enchanted ring round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp blessedRingGame)))
  let uncursedCursedRingId : Bits32
      uncursedCursedRingId = g0.nextItemId
      uncursedCursedRingGame : Game
      uncursedCursedRingGame =
        { items := MkItem uncursedCursedRingId (Ring RingAddStrength) InPack 1 (-1)
                          False 0 False 0 :: g0.items
        , nextItemId := uncursedCursedRingId + 1
        , foundItems := [uncursedCursedRingId]
        , player := { inventory := [uncursedCursedRingId] } g0.player
        } g0
  check "a save with an uncursed negatively enchanted ring round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp uncursedCursedRingGame)))
  let zeroCursedWeaponId : Bits32
      zeroCursedWeaponId = g0.nextItemId
      zeroCursedWeaponGame : Game
      zeroCursedWeaponGame =
        { items := MkItem zeroCursedWeaponId (Weapon Dagger) InPack 1 0
                          True 0 False 0 :: g0.items
        , nextItemId := zeroCursedWeaponId + 1
        , foundItems := [zeroCursedWeaponId]
        , player := { inventory := [zeroCursedWeaponId] } g0.player
        } g0
  check "a save with a cursed weapon at zero enchantment is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp zeroCursedWeaponGame)))
  let zeroCursedArmorId : Bits32
      zeroCursedArmorId = g0.nextItemId
      zeroCursedArmorGame : Game
      zeroCursedArmorGame =
        { items := MkItem zeroCursedArmorId (Armor LeatherArmor) InPack 1 0
                          True 0 False 0 :: g0.items
        , nextItemId := zeroCursedArmorId + 1
        , foundItems := [zeroCursedArmorId]
        , player := { inventory := [zeroCursedArmorId] } g0.player
        } g0
  check "a save with a cursed armor at zero enchantment is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp zeroCursedArmorGame)))
  let splitCursedWeaponId : Bits32
      splitCursedWeaponId = g0.nextItemId
      splitCursedWeaponGame : Game
      splitCursedWeaponGame =
        { items := MkItem splitCursedWeaponId (Weapon Dagger) InPack 1 (-1)
                          True 0 False 0 :: g0.items
        , nextItemId := splitCursedWeaponId + 1
        , foundItems := [splitCursedWeaponId]
        , player := { inventory := [splitCursedWeaponId] } g0.player
        } g0
  check "a save with a cursed weapon and mismatched hit bonus is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp splitCursedWeaponGame)))
  let uncursedSplitWeaponId : Bits32
      uncursedSplitWeaponId = g0.nextItemId
      uncursedSplitWeaponGame : Game
      uncursedSplitWeaponGame =
        { items := MkItem uncursedSplitWeaponId (Weapon Dagger) InPack 1 (-2)
                          False 0 False 1 :: g0.items
        , nextItemId := uncursedSplitWeaponId + 1
        , foundItems := [uncursedSplitWeaponId]
        , player := { inventory := [uncursedSplitWeaponId] } g0.player
        } g0
  check "a save with an uncursed split weapon round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp uncursedSplitWeaponGame)))
  let cursedArmorId : Bits32
      cursedArmorId = g0.nextItemId
      cursedArmorGame : Game
      cursedArmorGame =
        { items := MkItem cursedArmorId (Armor LeatherArmor) InPack 1 (-2)
                          True 0 False 0 :: g0.items
        , nextItemId := cursedArmorId + 1
        , foundItems := [cursedArmorId]
        , player := { inventory := [cursedArmorId] } g0.player
        } g0
  check "a save with a cursed armor at negative enchantment round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp cursedArmorGame)))
  let stackedPotionId : Bits32
      stackedPotionId = g0.nextItemId
      stackedPotionGame : Game
      stackedPotionGame =
        { items := MkItem stackedPotionId (Potion PotionHealing) InPack 2 0
                          False 0 False 0 :: g0.items
        , nextItemId := stackedPotionId + 1
        , foundItems := [stackedPotionId]
        , player := { inventory := [stackedPotionId] } g0.player
        } g0
  check "a save with a potion count above one is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp stackedPotionGame)))
  let singlePotionId : Bits32
      singlePotionId = g0.nextItemId
      singlePotionGame : Game
      singlePotionGame =
        { items := MkItem singlePotionId (Potion PotionHealing) InPack 1 0
                          False 0 False 0 :: g0.items
        , nextItemId := singlePotionId + 1
        , foundItems := [singlePotionId]
        , player := { inventory := [singlePotionId] } g0.player
        } g0
  check "a save with a single potion round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp singlePotionGame)))
  let hugeGoldId : Bits32
      hugeGoldId = g0.nextItemId
      hugeGoldGame : Game
      hugeGoldGame =
        { items := MkItem hugeGoldId Gold (OnFloor 1 g0.player.pos) 261 0
                          False 0 False 0 :: g0.items
        , nextItemId := hugeGoldId + 1
        } g0
  check "a save with gold above 260 pieces is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp hugeGoldGame)))
  let goldPileId : Bits32
      goldPileId = g0.nextItemId
      goldPileGame : Game
      goldPileGame =
        { items := MkItem goldPileId Gold (OnFloor 1 g0.player.pos) 25 0
                          False 0 False 0 :: g0.items
        , nextItemId := goldPileId + 1
        } g0
  check "a save with a gold pile round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp goldPileGame)))
  let amuletOneId : Bits32
      amuletOneId = g0.nextItemId
      amuletTwoId : Bits32
      amuletTwoId = amuletOneId + 1
      twoAmulets : Game
      twoAmulets =
        { items := [ newItem amuletOneId Amulet InPack
                   , newItem amuletTwoId Amulet (OnFloor 1 g0.player.pos)
                   ] ++ g0.items
        , nextItemId := amuletTwoId + 1
        , foundItems := [amuletOneId]
        , player := { inventory := [amuletOneId] } g0.player
        } g0
  check "a save with two amulets is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp twoAmulets)))
  let floorAmulet : Game
      floorAmulet =
        { items := newItem amuletOneId Amulet (OnFloor 1 g0.player.pos)
                     :: g0.items
        , nextItemId := amuletOneId + 1
        } g0
  check "a save with one amulet on the floor round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp floorAmulet)))
  let armorId : Bits32
      armorId = g0.nextItemId
      ringId : Bits32
      ringId = armorId + 1
      armorItem : Item
      armorItem = newItem armorId (Armor LeatherArmor) InPack
      ringItem : Item
      ringItem = MkItem ringId (Ring RingProtection) InPack 1 2 False 0 False 0
      armoredGame : Game
      armoredGame =
        { items := armorItem :: ringItem :: g0.items
        , nextItemId := ringId + 1
        , foundItems := [armorId, ringId]
        , player := { inventory := [armorId, ringId]
                    , worn := Just armorId
                    , leftRing := Just ringId
                    , armor := 8
                    , ringArmor := 2
                    } g0.player
        } g0
  check "a save with valid equipped armor and ring round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp armoredGame)))
  let armorInWeaponSlot : Game
      armorInWeaponSlot =
        { player := { wielded := Just armorId } armoredGame.player }
        armoredGame
  check "a save with armor in the weapon slot is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp armorInWeaponSlot)))
  let weaponInArmorSlot : Game
      weaponInArmorSlot =
        { player := { worn := Just equippedId } equippedGame.player }
        equippedGame
  check "a save with a weapon in the armor slot is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp weaponInArmorSlot)))
  let armorInRingSlot : Game
      armorInRingSlot =
        { player := { leftRing := Just armorId } armoredGame.player }
        armoredGame
  check "a save with a non-ring in a ring slot is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp armorInRingSlot)))
  let sameRingTwice : Game
      sameRingTwice =
        { player := { rightRing := Just ringId, ringArmor := 4 }
                      armoredGame.player } armoredGame
  check "a save with the same ring in both slots is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp sameRingTwice)))
  let tamperedWeapon : Game
      tamperedWeapon =
        { player := { weaponBonus := 9 } equippedGame.player } equippedGame
  check "a save with a tampered weapon profile is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp tamperedWeapon)))
  let tamperedHit : Game
      tamperedHit =
        { player := { weaponHitBonus := 9 } equippedGame.player } equippedGame
  check "a save with a tampered weapon hit profile is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp tamperedHit)))
  let splitId : Bits32
      splitId = g0.nextItemId
      splitItem : Item
      splitItem = MkItem splitId (Weapon Dagger) InPack 1 1 False 0 False 2
      splitGame : Game
      splitGame =
        { items := splitItem :: g0.items
        , nextItemId := splitId + 1
        , foundItems := [splitId]
        , player := { inventory := [splitId]
                    , wielded := Just splitId
                    , weaponDice := 1, weaponSides := 6
                    , weaponBonus := 1, weaponHitBonus := 2
                    } g0.player
        } g0
  check "a split weapon bonus round-trips"
    (case saveFromJSON (saveToJSON Manual stamp splitGame) of
       Just saved => case (find (\i => i.id == splitId) saved.game.items,
                           saved.game.player.weaponBonus,
                           saved.game.player.weaponHitBonus) of
                       (Just i, d, h) => i.enchant == 1 && i.hitBonus == 2
                                          && d == 1 && h == 2
                       _ => False
       Nothing => False)
  let nonWeaponHit : Item
      nonWeaponHit = { hitBonus := 1 } armorItem
      nonWeaponHitGame : Game
      nonWeaponHitGame =
        { items := nonWeaponHit :: ringItem :: g0.items
        , nextItemId := ringId + 1
        , foundItems := [armorId, ringId]
        , player := { inventory := [armorId, ringId]
                    , worn := Just armorId
                    , leftRing := Just ringId
                    , armor := 8
                    , ringArmor := 2
                    } g0.player
        } g0
  check "a save with a hit bonus on non-weapon equipment is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp nonWeaponHitGame)))
  let legacyWeaponJSON : JSON
      legacyWeaponJSON =
        case itemToJSON splitItem of
          JObject fs => JObject (removeField "hitBonus" fs)
          other => other
  check "a legacy weapon item defaults its hit bonus to the enchantment"
    (case itemFromJSON legacyWeaponJSON of
       Just i => i.enchant == 1 && i.hitBonus == 1
       Nothing => False)
  let legacyArmorJSON : JSON
      legacyArmorJSON =
        case itemToJSON armorItem of
          JObject fs => JObject (removeField "hitBonus" fs)
          other => other
  check "a legacy non-weapon item defaults its hit bonus to zero"
    (case itemFromJSON legacyArmorJSON of
       Just i => i.hitBonus == 0
       Nothing => False)
  let legacyPlayerSave : JSON
      legacyPlayerSave =
        case saveToJSON Manual stamp splitGame of
          JObject top =>
            case lookup "game" top of
              Just (JObject gs) =>
                JObject (replaceField "game"
                  (JObject (map (\p =>
                    if fst p == "player"
                       then (fst p, case snd p of
                                      JObject ps =>
                                        JObject (removeField "weaponHitBonus" ps)
                                      other => other)
                       else if fst p == "items"
                               then (fst p, stripItemsHitBonus (snd p))
                               else p) gs)) top)
              _ => JObject top
          other => other
  check "a legacy save defaults the player hit bonus to the damage bonus"
    (case saveFromJSON legacyPlayerSave of
       Just saved => saved.game.player.weaponBonus == 1
                     && saved.game.player.weaponHitBonus == 1
                     && (case find (\i => i.id == splitId) saved.game.items of
                           Just i => i.hitBonus == 1
                           Nothing => False)
       Nothing => False)
  let tamperedArmor : Game
      tamperedArmor =
        { player := { armor := 2 } armoredGame.player } armoredGame
  check "a save with a tampered armor class is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp tamperedArmor)))
  let tamperedRing : Game
      tamperedRing =
        { player := { ringArmor := 9 } armoredGame.player } armoredGame
  check "a save with tampered ring bonuses is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp tamperedRing)))
  let noMaxHp : Game
      noMaxHp =
        { player := { hp := 0, maxHp := 0 } g0.player } g0
  check "a save with a non-positive max HP is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp noMaxHp)))
  let noMaxStrength : Game
      noMaxStrength =
        { player := { strength := 0, maxStrength := 0 } g0.player } g0
  check "a save with a non-positive max strength is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp noMaxStrength)))
  let tooHighLevel : Game
      tooHighLevel = { player := { level := 22 } g0.player } g0
  check "a save above the maximum player level is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp tooHighLevel)))
  let expBelowLevel : Game
      expBelowLevel = { player := { level := 2 } g0.player } g0
  check "a save with experience below its level is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp expBelowLevel)))
  let expReachesNext : Game
      expReachesNext = { player := { exp := 10 } g0.player } g0
  check "a save with enough experience for the next level is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp expReachesNext)))
  let expAtLevelTwo : Game
      expAtLevelTwo = { player := { level := 2, exp := 10 } g0.player } g0
  check "a save with experience at its level threshold round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp expAtLevelTwo)))
  let maxLevelExp : Game
      maxLevelExp = { player := { level := 21, exp := 8000000 } g0.player } g0
  check "a max-level save at the final threshold round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp maxLevelExp)))
  let overfed : Game
      overfed = { player := { hunger := 2001 } g0.player } g0
  check "a save with hunger above the stomach limit is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp overfed)))
  let aliveAtZero : Game
      aliveAtZero = { player := { hp := 0 } g0.player } g0
  check "a save with zero HP but no outcome is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp aliveAtZero)))
  let deadWithHp : Game
      deadWithHp = { over := Just (Dead Starved) } g0
  check "a save with a dead outcome and positive HP is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp deadWithHp)))
  let deadAtZero : Game
      deadAtZero =
        { player := { hp := 0, hunger := -850 } g0.player
        , over := Just (Dead Starved)
        } g0
  check "a save with a starved outcome and zero HP round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp deadAtZero)))
  let starvedWithHunger : Game
      starvedWithHunger =
        { player := { hp := 0 } g0.player
        , over := Just (Dead Starved)
        } g0
  check "a save with a starved outcome and non-starving hunger is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp starvedWithHunger)))
  let deadAtStarvation : Game
      deadAtStarvation =
        { player := { hp := 0, hunger := -850 } g0.player
        , over := Just (Dead Drained)
        } g0
  check "a save with a non-starved death at starvation hunger is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp deadAtStarvation)))
  let boltDeath : Game
      boltDeath =
        { player := { hp := 0 } g0.player
        , over := Just (Dead (OtherDeath "killed by a bolt"))
        } g0
  check "a save killed by a reflected bolt round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp boltDeath)))
  let poisonDeath : Game
      poisonDeath =
        { player := { hp := 0 } g0.player
        , over := Just (Dead (OtherDeath "poison"))
        } g0
  check "a save with an unreachable poison death is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp poisonDeath)))
  let unknownDeath : Game
      unknownDeath =
        { player := { hp := 0 } g0.player
        , over := Just (Dead (OtherDeath "fell into a pit"))
        } g0
  check "a save with an unknown other death is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp unknownDeath)))
  let drainedDeath : Game
      drainedDeath =
        { player := { hp := 0 } g0.player
        , over := Just (Dead Drained)
        } g0
  check "a save with an unreachable drained death is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp drainedDeath)))
  let aliveStarving : Game
      aliveStarving = { player := { hunger := -850 } g0.player } g0
  check "a save with living HP at starvation hunger is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp aliveStarving)))
  let wonWithoutAmulet : Game
      wonWithoutAmulet = { over := Just Won } g0
  check "a save with a won outcome and no amulet is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp wonWithoutAmulet)))
  let amuletId : ItemId
      amuletId = g0.nextItemId
      wonAlive : Game
      wonAlive =
        { items := newItem amuletId Amulet InPack :: g0.items
        , nextItemId := amuletId + 1
        , foundItems := [amuletId]
        , player := { inventory := amuletId :: g0.player.inventory } g0.player
        , over := Just Won
        } g0
  check "a save with a won outcome, amulet and positive HP round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp wonAlive)))
  let wonAtDepthTwo : Game
      wonAtDepthTwo =
        let lvl1 = currentLevel wonAlive
            lvl2 = { depth := 2 } lvl1
            lvl1' = { monsters := [], traps := [] } lvl1
        in { depth := 2
           , levels := [lvl2, lvl1']
           , items := [newItem amuletId Amulet InPack]
           , nextItemId := amuletId + 1
           , player := { inventory := [amuletId] } wonAlive.player
           } wonAlive
  check "a save with a won outcome above depth 1 is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp wonAtDepthTwo)))
  let wonOffStairs : Game
      wonOffStairs =
        case (currentLevel wonAlive).downStairs of
          Just c =>
            updateCurrentLevel
              (\l => { explored := setBit c.x c.y l.explored } l)
              ({ player := { pos := c } wonAlive.player } wonAlive)
          Nothing => wonAlive
  check "a save with a won outcome off the up staircase is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp wonOffStairs)))
  let combatCell : Coord
      combatCell = MkCoord 10 18
      besideCell : Coord
      besideCell = MkCoord 11 18
      combatBase : Game
      combatBase =
        updateCurrentLevel
          (\l => { monsters := [], traps := []
                 , tiles := setTile combatCell Floor
                              (setTile besideCell Floor
                                 (setTile (MkCoord 13 18) Floor l.tiles))
                 , explored := setBit 13 18
                                 (setBit besideCell.x besideCell.y
                                    (setBit combatCell.x combatCell.y
                                       l.explored))
                 } l)
          ({ player := { pos := combatCell } g0.player
           , visible := setBit 13 18
                          (setBit besideCell.x besideCell.y
                             (setBit combatCell.x combatCell.y g0.visible))
           } g0)
      monsterDeath : Game
      monsterDeath =
        let m = MkMonster g0.nextMonsterId Emu besideCell 4 4 Asleep []
        in updateCurrentLevel
             (\l => { monsters := [m] } l)
             ({ nextMonsterId := g0.nextMonsterId + 1
              , player := { hp := 0 } combatBase.player
              , over := Just (Dead (KilledBy Emu))
              } combatBase)
  check "a save killed by an adjacent monster round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp monsterDeath)))
  let distantMonsterDeath : Game
      distantMonsterDeath =
        let m = MkMonster g0.nextMonsterId Emu (MkCoord 13 18) 4 4 Asleep []
        in updateCurrentLevel
             (\l => { monsters := [m] } l)
             ({ nextMonsterId := g0.nextMonsterId + 1
              , player := { hp := 0 } combatBase.player
              , over := Just (Dead (KilledBy Emu))
              } combatBase)
  check "a save killed by a distant monster is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp distantMonsterDeath)))
  let distantDragonDeath : Game
      distantDragonDeath =
        let m = MkMonster g0.nextMonsterId Dragon (MkCoord 13 18) 80 80 Awake []
        in updateCurrentLevel
             (\l => { monsters := [m] } l)
             ({ nextMonsterId := g0.nextMonsterId + 1
              , player := { hp := 0 } combatBase.player
              , over := Just (Dead (KilledBy Dragon))
              } combatBase)
  check "a save killed by a distant fire-breathing dragon round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp distantDragonDeath)))
  let noMonsterDeath : Game
      noMonsterDeath =
        { player := { hp := 0 } g0.player
        , over := Just (Dead (KilledBy Dragon))
        } g0
  check "a save killed by an absent monster is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp noMonsterDeath)))
  let trapCell : Coord
      trapCell = MkCoord 10 18
      trapDeath : Game
      trapDeath =
        updateCurrentLevel
          (\l => { traps := [MkTrap trapCell ArrowTrap True]
                 , tiles := setTile trapCell Floor l.tiles
                 , explored := setBit trapCell.x trapCell.y l.explored
                 } l)
          ({ player := { pos := trapCell, hp := 0 } g0.player
           , over := Just (Dead (KilledByTrap ArrowTrap))
           } g0)
  check "a save killed by a revealed trap under the player round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp trapDeath)))
  let bearTrapDeath : Game
      bearTrapDeath =
        updateCurrentLevel
          (\l => { traps := [MkTrap trapCell Bear True] } l)
          ({ over := Just (Dead (KilledByTrap Bear)) } trapDeath)
  check "a save killed by a bear trap is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp bearTrapDeath)))
  let dartTrapDeath : Game
      dartTrapDeath =
        updateCurrentLevel
          (\l => { traps := [MkTrap trapCell DartTrap True] } l)
          ({ over := Just (Dead (KilledByTrap DartTrap)) } trapDeath)
  check "a save killed by a dart trap under the player round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp dartTrapDeath)))
  let trapdoorDeath : Game
      trapdoorDeath =
        updateCurrentLevel
          (\l => { traps := [MkTrap trapCell TrapDoor True] } l)
          ({ over := Just (Dead (KilledByTrap TrapDoor)) } trapDeath)
  check "a save killed by a trapdoor above depth 26 is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp trapdoorDeath)))
  let deepLevel : Int32 -> Level
      deepLevel d =
        let base = { depth := d, monsters := [], traps := []
                   , tiles := setTile trapCell Floor
                                (currentLevel g0).tiles
                   } (currentLevel g0)
            downExplored = case base.downStairs of
                             Just c => setBit c.x c.y base.explored
                             Nothing => base.explored
            upExplored = case base.upStairs of
                           Just c => setBit c.x c.y downExplored
                           Nothing => downExplored
        in if d == 26
              then { downStairs := Nothing
                   , explored := setBit trapCell.x trapCell.y upExplored
                   } base
              else { explored := downExplored } base
      deepTrapdoorDeath : Game
      deepTrapdoorDeath =
        let levels = map deepLevel [26, 25 .. 1]
            lvl26 : Level
            lvl26 = case levels of
                      (l :: _) => { traps := [MkTrap trapCell TrapDoor True]
                                  } l
                      [] => currentLevel g0
        in { depth := 26
           , levels := lvl26 :: drop 1 levels
           , player := { pos := trapCell, hp := 0 } g0.player
           , over := Just (Dead (KilledByTrap TrapDoor))
           } g0
  check "a save killed by a trapdoor at depth 26 round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp deepTrapdoorDeath)))
  let noTrapDeath : Game
      noTrapDeath =
        updateCurrentLevel (\l => { traps := [] } l)
          ({ player := { hp := 0 } g0.player
           , over := Just (Dead (KilledByTrap ArrowTrap))
           } g0)
  check "a save killed by an absent trap is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp noTrapDeath)))
  let hiddenKillerTrap : Game
      hiddenKillerTrap =
        case (currentLevel trapDeath).traps of
          (_ :: rest) =>
            updateCurrentLevel
              (\l => { traps := MkTrap trapCell ArrowTrap False :: rest } l)
              trapDeath
          [] => trapDeath
  check "a save killed by a hidden trap under the player is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp hiddenKillerTrap)))
  let distantKillerTrap : Game
      distantKillerTrap =
        updateCurrentLevel
          (\l => { traps := [MkTrap (MkCoord 11 18) ArrowTrap True]
                  , tiles := setTile (MkCoord 11 18) Floor l.tiles
                  , explored := setBit 11 18 l.explored
                  } l)
          trapDeath
  check "a save killed by a revealed trap elsewhere is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp distantKillerTrap)))
  let deadMonsterOnLevel : Monster
      deadMonsterOnLevel =
        MkMonster g0.nextMonsterId Emu (MkCoord 10 5) 0 4 Asleep []
      deadMonsterGame : Game
      deadMonsterGame =
        updateCurrentLevel
          (\l => { monsters := l.monsters ++ [deadMonsterOnLevel] } l)
          ({ nextMonsterId := g0.nextMonsterId + 1 } g0)
  check "a save with a zero-HP monster is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp deadMonsterGame)))
  let apps = g0.appearances
      missingApp : Game
      missingApp =
        case apps of
          (_ :: rest) => { appearances := rest } g0
          [] => g0
  check "a save missing an appearance kind is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp missingApp)))
  let duplicateKindApp : Game
      duplicateKindApp =
        case apps of
          (first :: _) => { appearances := apps ++ [first] } g0
          [] => g0
  check "a save with a duplicate appearance kind is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp duplicateKindApp)))
  let badAppName : Game
      badAppName =
        case apps of
          ((k, _) :: rest) =>
            { appearances := (k, "bogus appearance") :: rest } g0
          [] => g0
  check "a save with an unknown appearance name is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp badAppName)))
  let duplicateAppName : Game
      duplicateAppName =
        case apps of
          ((k1, n1) :: (k2, _) :: rest) =>
            { appearances := (k1, n1) :: (k2, n1) :: rest } g0
          _ => g0
  check "a save with a duplicate appearance name is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp duplicateAppName)))
  let nonAppearanceKind : Game
      nonAppearanceKind =
        case apps of
          ((_, n) :: rest) =>
            { appearances := (Food FoodRation, n) :: rest } g0
          [] => g0
  check "a save with a non-appearance kind in the appearance table is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp nonAppearanceKind)))
  let duplicateKnown : Game
      duplicateKnown =
        { knownKinds := [Potion PotionHealing, Potion PotionHealing] } g0
  check "a save with duplicate known kinds is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp duplicateKnown)))
  let uniqueKnown : Game
      uniqueKnown =
        { knownKinds := [Potion PotionHealing, Scroll ScrollFoodDetection] } g0
  check "a save with unique known kinds round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp uniqueKnown)))
  let knownFood : Game
      knownFood = { knownKinds := [Food FoodRation] } g0
  check "a save with a known food kind is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp knownFood)))
  let knownGold : Game
      knownGold = { knownKinds := [Gold] } g0
  check "a save with a known gold kind is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp knownGold)))
  let knownAmulet : Game
      knownAmulet = { knownKinds := [Amulet] } g0
  check "a save with a known amulet kind is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp knownAmulet)))
  let knownEquipment : Game
      knownEquipment =
        { knownKinds := [Weapon Dagger, Armor LeatherArmor] } g0
  check "a save with known weapon and armor kinds round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp knownEquipment)))
  let duplicateFound : Game
      duplicateFound = { foundItems := [1, 1] } g0
  check "a save with duplicate found items is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp duplicateFound)))
  let uniqueFound : Game
      uniqueFound = { foundItems := [0, 1] } g0
  check "a save with unique found items round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp uniqueFound)))
  let lvlAtOne : Level
      lvlAtOne = currentLevel g0
      lvlAtTwo : Level
      lvlAtTwo =
        let down = fromMaybe (MkCoord 0 0) lvlAtOne.downStairs
        in { depth := 2
           , explored := setBit down.x down.y lvlAtOne.explored
           } lvlAtOne
      emptyAtOne : Level
      emptyAtOne = { monsters := [], traps := [] } lvlAtOne
      noCarried : List Item
      noCarried = filter (\i => case i.location of
                                   CarriedBy _ => False
                                   _ => True) g0.items
      misorderedLevels : Game
      misorderedLevels =
        { levels := [lvlAtTwo, emptyAtOne]
        , items := noCarried
        } g0
  check "a save whose current level is not first is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp misorderedLevels)))
  let orderedLevels : Game
      orderedLevels =
        { levels := [emptyAtOne, lvlAtTwo]
        , items := noCarried
        } g0
  check "a save with the current level first round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp orderedLevels)))
  let bareAtTwo : Level
      bareAtTwo = { depth := 2 } emptyAtOne
      hiddenDownStairs : Game
      hiddenDownStairs =
        { levels := [emptyAtOne, bareAtTwo]
        , items := noCarried
        } g0
  check "a save with an unexplored lower level down staircase is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp hiddenDownStairs)))
  let emptyAtTwo : Level
      emptyAtTwo = { depth := 2, monsters := [], traps := [] } lvlAtOne
      emptyAtThree : Level
      emptyAtThree = { depth := 3, monsters := [], traps := [] } lvlAtOne
      noItems : Game
      noItems =
        { items := []
        , player := { inventory := [] } g0.player
        , previousRoom := Nothing
        } g0
      onlyLevelTwo : Game
      onlyLevelTwo =
        { depth := 2, levels := [emptyAtTwo] } noItems
  check "a save missing the first level is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp onlyLevelTwo)))
  let gapLevels : Game
      gapLevels =
        { levels := [emptyAtOne, emptyAtThree] } noItems
  check "a save with a gap in the level ladder is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp gapLevels)))
  let negativeMessageTurn : Game
      negativeMessageTurn =
        { messages := [mkMessage (-1) SystemMsg Welcome] } g0
  check "a save with a negative message turn is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp negativeMessageTurn)))
  let zeroMessageTurn : Game
      zeroMessageTurn = { messages := [mkMessage 0 StoryMsg Welcome] } g0
  check "a save with a zero message turn round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp zeroMessageTurn)))
  let futureMessageTurn : Game
      futureMessageTurn =
        { messages := [mkMessage 1 SystemMsg Welcome] } g0
  check "a save with a message turn beyond the game turn is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp futureMessageTurn)))
  let outOfOrderMessages : Game
      outOfOrderMessages =
        { turn := 2
        , messages := [ mkMessage 1 SystemMsg Welcome
                      , mkMessage 2 StoryMsg Welcome ]
        } g0
  check "a save with message turns out of order is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp outOfOrderMessages)))
  let newestFirstMessages : Game
      newestFirstMessages =
        { turn := 2
        , messages := [ mkMessage 2 SystemMsg Welcome
                      , mkMessage 2 StoryMsg Welcome
                      , mkMessage 1 SystemMsg Welcome
                      , mkMessage 0 StoryMsg Welcome ]
        } g0
  check "a save with newest-first message turns round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp newestFirstMessages)))
  let tooQuiet : Game
      tooQuiet = { turn := 1, quietTurns := 2 } g0
  check "a save with quiet turns beyond the turn count is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp tooQuiet)))
  let fullyQuiet : Game
      fullyQuiet = { turn := 2, quietTurns := 2 } g0
  check "a save with quiet turns equal to the turn count round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp fullyQuiet)))
  let oobPlayer : Game
      oobPlayer = { player := ({ pos := MkCoord 80 0 } g0.player) } g0
  check "a save with an out-of-bounds player position is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp oobPlayer)))
  let rockPlayer : Game
      rockPlayer =
        { player := ({ pos := MkCoord 0 0 } g0.player) } g0
  check "a save with the player standing in rock is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp rockPlayer)))
  let doorPlayer : Game
      doorPlayer =
        updateCurrentLevel
          (\l => { tiles := setTile (MkCoord 0 0) (Door Closed) l.tiles
                 , explored := setBit 0 0 l.explored
                 } l)
          ({ player := ({ pos := MkCoord 0 0 } g0.player)
           , visible := setBit 0 0 g0.visible
           } g0)
  check "a save with the player on a closed door round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp doorPlayer)))
  let oobFloorItem : Game
      oobFloorItem =
        { items := newItem g0.nextItemId (Food FoodRation)
                     (OnFloor 1 (MkCoord (-1) 0)) :: g0.items
        , nextItemId := g0.nextItemId + 1
        } g0
  check "a save with an out-of-bounds floor item is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp oobFloorItem)))
  let rockFloorItem : Game
      rockFloorItem =
        { items := newItem g0.nextItemId (Food FoodRation)
                     (OnFloor 1 (MkCoord 0 0)) :: g0.items
        , nextItemId := g0.nextItemId + 1
        } g0
  check "a save with a floor item in rock is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp rockFloorItem)))
  let itemBase : Game
      itemBase =
        updateCurrentLevel
          (\l => { tiles := setTile (MkCoord 10 18) Floor l.tiles } l)
          ({ items := filter (\i => case i.location of
                                         CarriedBy _ => False
                                         _ => True)
                             g0.items } g0)
  let roomFloorItem : Game
      roomFloorItem =
        { items := newItem g0.nextItemId (Food FoodRation)
                     (OnFloor 1 (MkCoord 10 18)) :: itemBase.items
        , nextItemId := g0.nextItemId + 1
        } itemBase
  check "a save with a floor item on a floor tile round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp roomFloorItem)))
  let occupiedBase : Game
      occupiedBase =
        updateCurrentLevel
          (\l => { monsters := [], traps := []
                , tiles := setTile (MkCoord 10 18) Floor
                             (setTile (MkCoord 11 18) Floor
                                (setTile (MkCoord 12 18) Floor
                                   (setTile (MkCoord 13 18) Floor l.tiles)))
                } l)
          ({ items := filter (\i => case i.location of
                                         CarriedBy _ => False
                                         _ => True)
                            g0.items } g0)
  let stackedMonsters : Game
      stackedMonsters =
        let m1 = MkMonster g0.nextMonsterId Emu (MkCoord 10 18) 4 4 Asleep []
            m2 = MkMonster (g0.nextMonsterId + 1) Orc (MkCoord 10 18) 4 4 Asleep []
        in updateCurrentLevel
             (\l => { monsters := [m1, m2] } l)
             ({ nextMonsterId := g0.nextMonsterId + 2 } occupiedBase)
  check "a save with two monsters on one cell is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp stackedMonsters)))
  let packedGoldId : Bits32
      packedGoldId = g0.nextItemId
      packedGoldGame : Game
      packedGoldGame =
        { items := MkItem packedGoldId Gold InPack 5 0 False 0 False 0
                     :: g0.items
        , nextItemId := packedGoldId + 1
        , foundItems := [packedGoldId]
        , player := { inventory := [packedGoldId] } g0.player
        } g0
  check "a save with gold in the pack is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp packedGoldGame)))
  let carriedGold : Game
      carriedGold =
        let m = MkMonster g0.nextMonsterId Emu (MkCoord 10 18) 4 4 Asleep []
            gold = MkItem g0.nextItemId Gold (CarriedBy g0.nextMonsterId)
                         5 0 False 0 False 0
        in updateCurrentLevel
             (\l => { monsters := [m] } l)
             ({ items := gold :: occupiedBase.items
              , nextMonsterId := g0.nextMonsterId + 1
              , nextItemId := g0.nextItemId + 1
              } occupiedBase)
  check "a save with gold carried by a monster round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp carriedGold)))
  let stackedTraps : Game
      stackedTraps =
        let t1 = MkTrap (MkCoord 12 18) Bear False
            t2 = MkTrap (MkCoord 12 18) ArrowTrap False
        in updateCurrentLevel
             (\l => { traps := [t1, t2] } l) occupiedBase
  check "a save with two traps on one cell is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp stackedTraps)))
  let spreadOccupants : Game
      spreadOccupants =
        let m1 = MkMonster g0.nextMonsterId Emu (MkCoord 10 18) 4 4 Asleep []
            m2 = MkMonster (g0.nextMonsterId + 1) Orc (MkCoord 11 18) 4 4 Asleep []
            t1 = MkTrap (MkCoord 12 18) Bear False
            t2 = MkTrap (MkCoord 13 18) ArrowTrap False
        in updateCurrentLevel
             (\l => { monsters := [m1, m2], traps := [t1, t2] } l)
             ({ nextMonsterId := g0.nextMonsterId + 2 } occupiedBase)
  check "a save with distinct monster and trap cells round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp spreadOccupants)))
  let rockTrap : Game
      rockTrap =
        updateCurrentLevel
          (\l => { traps := [MkTrap (MkCoord 0 0) Bear False] } l)
          occupiedBase
  check "a save with a trap in rock is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp rockTrap)))
  let doorTrap : Game
      doorTrap =
        updateCurrentLevel
          (\l => { traps := [MkTrap (MkCoord 0 0) Bear False]
                 , tiles := setTile (MkCoord 0 0) (Door Closed) l.tiles
                 } l)
          occupiedBase
  check "a save with a trap on a closed door is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp doorTrap)))
  let openDoorTrap : Game
      openDoorTrap =
        updateCurrentLevel
          (\l => { traps := [MkTrap (MkCoord 0 0) Bear False]
                 , tiles := setTile (MkCoord 0 0) (Door Open) l.tiles
                 } l)
          occupiedBase
  check "a save with a trap on an open door is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp openDoorTrap)))
  let up = fromMaybe (MkCoord 0 0) (currentLevel g0).upStairs
      down = fromMaybe (MkCoord 0 0) (currentLevel g0).downStairs
      upStairsTrap : Game
      upStairsTrap =
        updateCurrentLevel (\l => { traps := [MkTrap up Bear False] } l)
          occupiedBase
      downStairsTrap : Game
      downStairsTrap =
        updateCurrentLevel (\l => { traps := [MkTrap down Bear False] } l)
          occupiedBase
  check "a save with a trap on the up stairs is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp upStairsTrap)))
  check "a save with a trap on the down stairs is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp downStairsTrap)))
  let startsLevel = currentLevel occupiedBase
      inAnyRoom : Coord -> Bool
      inAnyRoom c =
        any (\r => c.x >= r.x && c.x < r.x + r.w
                    && c.y >= r.y && c.y < r.y + r.h) startsLevel.rooms
      outsideCell : Coord
      outsideCell =
        fromMaybe (MkCoord 0 0)
          (Data.List.find (\c => not (inAnyRoom c))
               (filter (\c => case tileAt startsLevel.tiles c of
                                Just Corridor => True
                                _ => False)
                    (allWalkableCells startsLevel.tiles)))
      outsideUpStairs : Game
      outsideUpStairs =
        updateCurrentLevel
          (\l => { upStairs := Just outsideCell
                 , tiles := setTile outsideCell (Stairs Up) l.tiles
                 , explored := setBit outsideCell.x outsideCell.y l.explored
                 } l)
          occupiedBase
      outsideDownStairs : Game
      outsideDownStairs =
        updateCurrentLevel
          (\l => { downStairs := Just outsideCell
                 , tiles := setTile outsideCell (Stairs Down) l.tiles
                 , explored := setBit outsideCell.x outsideCell.y l.explored
                 } l)
          occupiedBase
  check "a save whose up stairs are outside rooms is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp outsideUpStairs)))
  check "a save whose down stairs are outside rooms is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp outsideDownStairs)))
  let trapCell : Coord
      trapCell = MkCoord 10 18
      onlyPlayerExplored : Game
      onlyPlayerExplored =
        let c = g0.player.pos
        in updateCurrentLevel
             (\l => { explored := setBit c.x c.y empty } l)
             ({ visible := setBit c.x c.y empty } occupiedBase)
      revealedTrap : Game
      revealedTrap =
        updateCurrentLevel
          (\l => { traps := [MkTrap trapCell Bear True]
                 , explored := setBit trapCell.x trapCell.y l.explored
                 } l)
          onlyPlayerExplored
  check "a save with a revealed trap on an explored cell round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp revealedTrap)))
  let revealedHiddenTrap : Game
      revealedHiddenTrap =
        updateCurrentLevel
          (\l => { traps := [MkTrap trapCell Bear True] } l)
          onlyPlayerExplored
  check "a save with a revealed trap on an unexplored cell is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp revealedHiddenTrap)))
  let rockMonster : Monster
      rockMonster = MkMonster g0.nextMonsterId Emu (MkCoord 0 0) 4 4 Asleep []
      rockMonsterGame : Game
      rockMonsterGame =
        updateCurrentLevel
          (\l => { monsters := [rockMonster] } l)
          ({ nextMonsterId := g0.nextMonsterId + 1 } occupiedBase)
  check "a save with a monster standing in rock is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp rockMonsterGame)))
  let doorMonster : Monster
      doorMonster = MkMonster g0.nextMonsterId Emu (MkCoord 0 0) 4 4 Asleep []
      doorMonsterGame : Game
      doorMonsterGame =
        updateCurrentLevel
          (\l => { monsters := [doorMonster]
                 , tiles := setTile (MkCoord 0 0) (Door Closed) l.tiles
                 } l)
          ({ nextMonsterId := g0.nextMonsterId + 1 } occupiedBase)
  check "a save with a monster on a closed door is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp doorMonsterGame)))
  let strongMonster : Game
      strongMonster =
        let m = MkMonster g0.nextMonsterId Emu (MkCoord 10 18) 9 9 Asleep []
        in updateCurrentLevel
             (\l => { monsters := [m] } l)
             ({ nextMonsterId := g0.nextMonsterId + 1 } occupiedBase)
  check "a save with a monster above its HP range is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp strongMonster)))
  let maxMonster : Game
      maxMonster =
        let m = MkMonster g0.nextMonsterId Emu (MkCoord 10 18) 8 8 Asleep []
        in updateCurrentLevel
             (\l => { monsters := [m] } l)
             ({ nextMonsterId := g0.nextMonsterId + 1 } occupiedBase)
  check "a save with a monster at its HP maximum round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp maxMonster)))
  let cancelledPlayer : Game
      cancelledPlayer =
        { player := { statuses := [MkStatus Cancelled 1] } g0.player } g0
  check "a save with a cancelled player status is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp cancelledPlayer)))
  let heldPlayer : Game
      heldPlayer =
        { player := { statuses := [MkStatus Held 4] } g0.player } g0
  check "a save with a held player status round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp heldPlayer)))
  let blindedMonster : Game
      blindedMonster =
        let m = MkMonster g0.nextMonsterId Emu (MkCoord 10 18) 4 4 Asleep
                       [MkStatus Blinded 3]
        in updateCurrentLevel
             (\l => { monsters := [m] } l)
             ({ nextMonsterId := g0.nextMonsterId + 1 } occupiedBase)
  check "a save with a blinded monster status is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp blindedMonster)))
  let slowedMonster : Game
      slowedMonster =
        let m = MkMonster g0.nextMonsterId Emu (MkCoord 10 18) 4 4 Asleep
                       [MkStatus Slowed 20]
        in updateCurrentLevel
             (\l => { monsters := [m] } l)
             ({ nextMonsterId := g0.nextMonsterId + 1 } occupiedBase)
  check "a save with a slowed monster status round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp slowedMonster)))
  let heldMonster : Game
      heldMonster =
        let m = MkMonster g0.nextMonsterId Emu (MkCoord 10 18) 4 4 Chasing
                       [MkStatus Held 1]
        in updateCurrentLevel
             (\l => { monsters := [m] } l)
             ({ nextMonsterId := g0.nextMonsterId + 1 } occupiedBase)
  check "a save with a held chasing monster round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp heldMonster)))
  let heldAsleepMonster : Game
      heldAsleepMonster =
        let m = MkMonster g0.nextMonsterId Emu (MkCoord 10 18) 4 4 Asleep
                       [MkStatus Held 1]
        in updateCurrentLevel
             (\l => { monsters := [m] } l)
             ({ nextMonsterId := g0.nextMonsterId + 1 } occupiedBase)
  check "a save with a held sleeping monster is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp heldAsleepMonster)))
  let mimickingXeroc : Game
      mimickingXeroc =
        let m = MkMonster g0.nextMonsterId Xeroc (MkCoord 10 18) 14 14 Asleep
                       [MkStatus Mimicking 1]
        in updateCurrentLevel
             (\l => { monsters := [m] } l)
             ({ nextMonsterId := g0.nextMonsterId + 1 } occupiedBase)
  check "a save with a mimicking xeroc round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp mimickingXeroc)))
  let mimickingCancelled : Game
      mimickingCancelled =
        let m = MkMonster g0.nextMonsterId Xeroc (MkCoord 10 18) 14 14 Asleep
                       [MkStatus Mimicking 1, MkStatus Cancelled 1]
        in updateCurrentLevel
             (\l => { monsters := [m] } l)
             ({ nextMonsterId := g0.nextMonsterId + 1 } occupiedBase)
  check "a save with a mimicking cancelled monster is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp mimickingCancelled)))
  let expiredPlayerStatus : Game
      expiredPlayerStatus =
        { player := { statuses := [MkStatus Held 0] } g0.player } g0
  check "a save with an expired player status is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp expiredPlayerStatus)))
  let confusableMonster : Game
      confusableMonster =
        let m = MkMonster g0.nextMonsterId Emu (MkCoord 10 18) 4 4 Asleep
                       [MkStatus Confused 1]
        in updateCurrentLevel
             (\l => { monsters := [m] } l)
             ({ nextMonsterId := g0.nextMonsterId + 1 } occupiedBase)
  check "a save with a timed monster confusion is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp confusableMonster)))
  let glowingPlayer : Game
      glowingPlayer =
        { player := { statuses := [MkStatus ConfuseNext 1] } g0.player } g0
  check "a save with a confuse-next player status round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp glowingPlayer)))
  let confusedMonster : Game
      confusedMonster =
        let m = MkMonster g0.nextMonsterId Emu (MkCoord 10 18) 4 4 Asleep
                       [MkStatus Confused 0]
        in updateCurrentLevel
             (\l => { monsters := [m] } l)
             ({ nextMonsterId := g0.nextMonsterId + 1 } occupiedBase)
  check "a save with a permanently confused monster round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp confusedMonster)))
  let upStairsCell : Coord
      upStairsCell = fromMaybe (MkCoord 10 18)
                       (currentLevel occupiedBase).upStairs
      hiddenStairsCell : Coord
      hiddenStairsCell =
        fromMaybe (MkCoord 10 18)
          (Data.List.find (\c => c /= upStairsCell)
                [MkCoord 10 18, MkCoord 11 18,
                 MkCoord 12 18, MkCoord 13 18])
      hiddenUpStairs : Game
      hiddenUpStairs =
        updateCurrentLevel
          (\l => { explored := setBit hiddenStairsCell.x hiddenStairsCell.y
                                   empty } l)
          ({ player := { pos := hiddenStairsCell } occupiedBase.player
           , visible := setBit hiddenStairsCell.x hiddenStairsCell.y empty
           } occupiedBase)
  check "a save with an unexplored up staircase is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp hiddenUpStairs)))
  let seenUpStairs : Game
      seenUpStairs =
        let explored = setBit hiddenStairsCell.x hiddenStairsCell.y
                         (setBit upStairsCell.x upStairsCell.y empty)
        in updateCurrentLevel
             (\l => { explored := explored } l)
             ({ player := { pos := hiddenStairsCell } occupiedBase.player
              , visible := setBit hiddenStairsCell.x hiddenStairsCell.y empty
              } occupiedBase)
  check "a save with an explored up staircase round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp seenUpStairs)))
  let overlongConfusion : Game
      overlongConfusion =
        { player := { statuses := [MkStatus Confused 21] } g0.player } g0
  check "a save with confusion above 20 turns is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp overlongConfusion)))
  let overlongMagic : Game
      overlongMagic =
        { player := { statuses := [MkStatus DetectMagic 3] } g0.player } g0
  check "a save with magic detection above 2 turns is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp overlongMagic)))
  let overlongLevitation : Game
      overlongLevitation =
        { player := { statuses := [MkStatus Levitated 32] } g0.player } g0
  check "a save with levitation above 31 turns is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp overlongLevitation)))
  let maxConfusion : Game
      maxConfusion =
        { player := { statuses := [MkStatus Confused 20] } g0.player } g0
  check "a save with confusion at 20 turns round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp maxConfusion)))
  let maxFaint : Game
      maxFaint =
        { player := { statuses := [MkStatus Fainted 11] } g0.player } g0
  check "a save with fainting at 11 turns round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp maxFaint)))
  let sharedCell : Game
      sharedCell =
        let m = MkMonster g0.nextMonsterId Emu (MkCoord 10 18) 4 4 Asleep []
        in updateCurrentLevel
             (\l => { monsters := [m]
                    , explored := setBit 10 18 l.explored
                    } l)
             ({ nextMonsterId := g0.nextMonsterId + 1
              , player := ({ pos := MkCoord 10 18 } g0.player)
              , visible := setBit 10 18 g0.visible
              } occupiedBase)
  check "a save with a monster on the player's cell is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp sharedCell)))
  let besidePlayer : Game
      besidePlayer =
        let m = MkMonster g0.nextMonsterId Emu (MkCoord 11 18) 4 4 Asleep []
        in updateCurrentLevel
             (\l => { monsters := [m]
                    , explored := setBit 10 18 l.explored
                    } l)
             ({ nextMonsterId := g0.nextMonsterId + 1
              , player := ({ pos := MkCoord 10 18 } g0.player)
              , visible := setBit 10 18 g0.visible
              } occupiedBase)
  check "a save with a monster beside the player round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp besidePlayer)))
  let strayVisible : Game
      strayVisible =
        updateCurrentLevel (\l => { explored := empty } l)
          ({ visible := setBit 0 0 empty } g0)
  check "a save with a visible cell that is not explored is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp strayVisible)))
  let hiddenVisible : Game
      hiddenVisible = { visible := empty } g0
  check "a save with no visible cells round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp hiddenVisible)))
  let unexploredPlayer : Game
      unexploredPlayer =
        updateCurrentLevel (\l => { explored := empty } l)
          ({ visible := empty } g0)
  check "a save whose player cell is not explored is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp unexploredPlayer)))
  let playerOnlyExplored : Game
      playerOnlyExplored =
        let c = g0.player.pos
        in updateCurrentLevel
             (\l => { explored := setBit c.x c.y empty } l)
             ({ visible := setBit c.x c.y empty } g0)
  check "a save with only the player cell explored round-trips"
    (isJust (saveFromJSON (saveToJSON Manual stamp playerOnlyExplored)))
  let oobMonster : Monster
      oobMonster = MkMonster g0.nextMonsterId Emu (MkCoord 10 22) 4 4 Asleep []
      oobMonsterGame : Game
      oobMonsterGame =
        updateCurrentLevel
          (\l => { monsters := l.monsters ++ [oobMonster] } l)
          ({ nextMonsterId := g0.nextMonsterId + 1 } g0)
  check "a save with an out-of-bounds monster is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp oobMonsterGame)))
  let oobTrap : Trap
      oobTrap = MkTrap (MkCoord (-1) 0) Bear False
      oobTrapGame : Game
      oobTrapGame =
        updateCurrentLevel (\l => { traps := l.traps ++ [oobTrap] } l) g0
  check "a save with an out-of-bounds trap is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp oobTrapGame)))
  let oobUpStairs : Game
      oobUpStairs =
        updateCurrentLevel
          (\l => { upStairs := Just (MkCoord 80 0) } l) g0
  check "a save with out-of-bounds up stairs is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp oobUpStairs)))
  let oobDownStairs : Game
      oobDownStairs =
        updateCurrentLevel
          (\l => { downStairs := Just (MkCoord 10 (-1)) } l) g0
  check "a save with out-of-bounds down stairs is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp oobDownStairs)))
  let noUpStairs : Game
      noUpStairs =
        updateCurrentLevel (\l => { upStairs := Nothing } l) g0
  check "a save without up stairs is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp noUpStairs)))
  let noDownStairs : Game
      noDownStairs =
        updateCurrentLevel (\l => { downStairs := Nothing } l) g0
  check "a save without down stairs before depth 26 is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp noDownStairs)))
  let wrongUpStairsTile : Game
      wrongUpStairsTile =
        updateCurrentLevel (\l => { upStairs := l.downStairs } l) g0
  check "a save whose up stairs point at a down stair is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp wrongUpStairsTile)))
  let negRoomX : Game
      negRoomX = withOnlyRooms [MkRoom (-1) 2 4 3 False] g0
  check "a save with a negative room x is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp negRoomX)))
  let negRoomY : Game
      negRoomY = withOnlyRooms [MkRoom 2 (-1) 4 3 False] g0
  check "a save with a negative room y is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp negRoomY)))
  let zeroWidthRoom : Game
      zeroWidthRoom = withOnlyRooms [MkRoom 2 2 0 3 False] g0
  check "a save with a zero-width room is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp zeroWidthRoom)))
  let negHeightRoom : Game
      negHeightRoom = withOnlyRooms [MkRoom 2 2 4 (-1) False] g0
  check "a save with a negative room height is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp negHeightRoom)))
  let rightRoom : Game
      rightRoom = withOnlyRooms [MkRoom 75 2 6 3 False] g0
  check "a save with a room past the right edge is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp rightRoom)))
  let bottomRoom : Game
      bottomRoom = withOnlyRooms [MkRoom 2 20 4 3 False] g0
  check "a save with a room past the bottom edge is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp bottomRoom)))
  let hugeRoomX : Game
      hugeRoomX = withOnlyRooms [MkRoom 2147483647 2 4 3 False] g0
  check "a save with a huge room x is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp hugeRoomX)))
  let overlappingRooms : Game
      overlappingRooms =
        withOnlyRooms [MkRoom 2 2 10 5 False, MkRoom 8 4 10 5 False] g0
  check "a save with overlapping rooms is rejected"
    (isNothing (saveFromJSON (saveToJSON Manual stamp overlappingRooms)))
  let cornerUp = MkCoord 78 20
      cornerDown = MkCoord 79 21
      cornerRoom : Game
      cornerRoom =
        updateCurrentLevel
          (\l => { rooms := [MkRoom 78 20 2 2 False]
                 , upStairs := Just cornerUp
                 , downStairs := Just cornerDown
                 , tiles := setTile cornerUp (Stairs Up)
                              (setTile cornerDown (Stairs Down) l.tiles)
                 , explored := setBit cornerUp.x cornerUp.y
                                (setBit cornerDown.x cornerDown.y l.explored)
                 } l)
          ({ previousRoom := Nothing } occupiedBase)
  check "a save with a room touching the far corner is accepted"
    (isJust (saveFromJSON (saveToJSON Manual stamp cornerRoom)))
  check "a save without a savedAt value is rejected"
    (isNothing (saveFromJSON
      (JObject [ ("schema", JString saveFileSchema)
               , ("kind", JString "manual")
               , ("gameVersion", JString version)
               , ("savedAt", JString "")
               , ("game", gameToJSON g0)
               ])))

  let savePath : String
      savePath = "/tmp/opencode/lambda-rogue-persist-save.json"
  removeIfPresent savePath
  savedManual <- saveGameAt savePath Manual g0
  loadedManual <- loadSaveAt savePath
  check "a save file round-trips through the atomic writer"
    (savedManual
     && (case loadedManual of
           Just saved => saved.kind == Manual
                         && gameDigest saved.game == g0Digest
           Nothing => False))
  savedAuto <- saveGameAt savePath Autosave g0
  loadedAuto <- loadSaveAt savePath
  backup <- readFile (savePath ++ ".bak")
  check "a replaced save keeps the previous file as .bak"
    (savedAuto && (case backup of
                     Left _ => False
                     Right _ => True)
     && (case loadedAuto of
           Just saved => saved.kind == Autosave
           Nothing => False))
  let unicodePath : String
      unicodePath = "/tmp/opencode/lambda-rogue-persist-unicode.json"
      unicodeGame : Game
      unicodeGame =
        { messages := [legacyMessage 0 SystemMsg "回復しました"] } g0
  removeIfPresent unicodePath
  unicodeSaved <- saveGameAt unicodePath Manual unicodeGame
  unicodeLoaded <- loadSaveAt unicodePath
  check "a save preserves non-ASCII messages"
    (unicodeSaved
     && (case unicodeLoaded of
           Just saved => map (\m => m.text) saved.game.messages
                           == ["回復しました"]
           Nothing => False))

  let keyedGame : Game
      keyedGame =
        { turn := 3
        , messages := [mkMessage 3 CombatMsg
                        (MonsterTakesDamage ThrownItem Orc 5)] } g0
      keyedMessage : Message
      keyedMessage = mkMessage 3 CombatMsg
                       (MonsterTakesDamage ThrownItem Orc 5)
  check "a save round-trips message keys and arguments"
    (case saveFromJSON (saveToJSON Manual stamp keyedGame) of
       Just saved => case saved.game.messages of
                       [m] => m.key == "monster-takes-damage"
                              && m.args == ["thrown", "orc", "5"]
                              && m.text == msgEn (MonsterTakesDamage ThrownItem Orc 5)
                       _ => False
       Nothing => False)
  check "a saved Japanese render uses the key and arguments"
    (renderMessage Japanese keyedMessage
     == "投げたものが当たった！ あなたはorcに5のダメージを与えた。")

  let legacyJSON : JSON
      legacyJSON =
        JObject [ ("turn", jsonInt 0)
                , ("kind", JString (messageKindText SystemMsg))
                , ("text", JString "old cave text")
                ]
      legacySave = replaceGameMessages (JArray [legacyJSON])
                     (saveToJSON Manual stamp g0)
  check "a pre-catalog save loads its English message"
    (case legacySave of
       Just json => case saveFromJSON json of
                      Just saved => case saved.game.messages of
                                      [m] => m.key == ""
                                             && m.args == []
                                             && renderMessage Japanese m
                                                == "old cave text"
                                      _ => False
                      Nothing => False
       Nothing => False)
  let badArgsJSON : JSON
      badArgsJSON =
        JObject [ ("turn", jsonInt 0)
                , ("kind", JString (messageKindText SystemMsg))
                , ("key", JString "damage")
                , ("args", JString "not a list")
                , ("text", JString "bad")
                ]
      badArgsSave = replaceGameMessages (JArray [badArgsJSON])
                      (saveToJSON Manual stamp g0)
  check "a save with malformed message arguments is rejected"
    (case badArgsSave of
       Just json => isNothing (saveFromJSON json)
       Nothing => False)
  removeIfPresent unicodePath
  removeIfPresent (unicodePath ++ ".bak")
  _ <- writeFile savePath "{broken save"
  brokenSave <- loadSaveAt savePath
  check "a malformed save file loads as Nothing"
    (isNothing brokenSave)
  removeIfPresent savePath
  removeIfPresent (savePath ++ ".bak")
  removeIfPresent "/tmp/opencode/lambda-rogue-persist-missing-save.json"
  missingSave <- loadSaveAt
                   "/tmp/opencode/lambda-rogue-persist-missing-save.json"
  check "a missing save file loads as Nothing"
    (isNothing missingSave)

  let lockPath : String
      lockPath = "/tmp/opencode/lambda-rogue-persist-session.lock"
  removeIfPresent lockPath
  firstLock <- acquireLockAt lockPath
  lockText <- readFile lockPath
  check "a session lock records the owning pid"
    (firstLock
     && (case lockText of
           Left _ => False
           Right text =>
             case parse text >>= field "pid" >>= asInt32 of
               Just _ => True
               Nothing => False))
  secondLock <- acquireLockAt lockPath
  check "a live session lock is not stolen"
    (not secondLock)
  releaseLockAt lockPath
  releasedLock <- readFile lockPath
  check "releasing a session lock removes it"
    (case releasedLock of
       Left _ => True
       Right _ => False)
  _ <- writeFile lockPath
         "{\"pid\":999999,\"startedAt\":\"2026-11-04T12:00:00Z\"}\n"
  staleLock <- acquireLockAt lockPath
  check "a lock held by a dead process is reclaimed"
    staleLock
  releaseLockAt lockPath
  _ <- writeFile lockPath "not a lock\n"
  damagedLock <- acquireLockAt lockPath
  check "an unreadable session lock is reclaimed"
    damagedLock
  releaseLockAt lockPath

  putStrLn "persistence tests passed"
