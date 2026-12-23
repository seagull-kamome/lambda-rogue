||| The pure turn resolver.
|||
||| `step` validates a command, resolves the player's action, then lets
||| every monster on the current level act in `MonsterId` order, and
||| finally recomputes the field of view.  A level change (stairs or a
||| trapdoor) skips the monster turn for the newly entered level.
module LambdaRogue.Core.Game

import Data.Bits
import Data.List
import Data.Maybe
import LambdaRogue.Core.Bitset
import LambdaRogue.Core.Combat
import LambdaRogue.Core.Dungeon
import LambdaRogue.Core.Fov
import LambdaRogue.Core.Geometry
import LambdaRogue.Core.Item
import LambdaRogue.Core.Message
import LambdaRogue.Core.Monster
import LambdaRogue.Core.Passage
import LambdaRogue.Core.Rng
import LambdaRogue.Core.Survival
import LambdaRogue.Core.Types

%default covering

public export
data Command
  = Move Dir
  | Wait
  | Search
  | PickUp
  | Quaff ItemId
  | Read ItemId
  | Eat ItemId
  | Wield ItemId
  | Wear ItemId
  | PutOnRing ItemId
  | TakeOff ItemId
  | Drop ItemId
  | Throw ItemId Dir
  | Zap ItemId Dir
  | Descend
  | Ascend

public export
Eq Command where
  Move a == Move b = a == b
  Wait == Wait = True
  Search == Search = True
  PickUp == PickUp = True
  Quaff a == Quaff b = a == b
  Read a == Read b = a == b
  Eat a == Eat b = a == b
  Wield a == Wield b = a == b
  Wear a == Wear b = a == b
  PutOnRing a == PutOnRing b = a == b
  TakeOff a == TakeOff b = a == b
  Drop a == Drop b = a == b
  Throw a d == Throw b e = a == b && d == e
  Zap a d == Zap b e = a == b && d == e
  Descend == Descend = True
  Ascend == Ascend = True
  _ == _ = False

public export
Show Command where
  show (Move d) = "Move " ++ show d
  show Wait = "Wait"
  show Search = "Search"
  show PickUp = "PickUp"
  show (Quaff i) = "Quaff " ++ show i
  show (Read i) = "Read " ++ show i
  show (Eat i) = "Eat " ++ show i
  show (Wield i) = "Wield " ++ show i
  show (Wear i) = "Wear " ++ show i
  show (PutOnRing i) = "PutOnRing " ++ show i
  show (TakeOff i) = "TakeOff " ++ show i
  show (Drop i) = "Drop " ++ show i
  show (Throw i d) = "Throw " ++ show i ++ " " ++ show d
  show (Zap i d) = "Zap " ++ show i ++ " " ++ show d
  show Descend = "Descend"
  show Ascend = "Ascend"

public export
data Event
  = PlayerMoved Coord
  | MonsterMoved MonsterId Coord
  | PlayerAttacked MonsterId Int32
  | MonsterAttacked MonsterId Int32
  | MonsterWoke MonsterId
  | MonsterDied MonsterId
  | ItemPicked ItemId
  | ItemUsed ItemId
  | ItemDropped ItemId
  | DoorOpened Coord
  | TrapTriggered TrapKind Coord
  | LevelChanged Depth
  | PlayerLevelUp Int32
  | PlayerDied
  | PlayerWon

public export
Show Event where
  show (PlayerMoved c) = "PlayerMoved " ++ show c
  show (MonsterMoved i c) = "MonsterMoved " ++ show i ++ " " ++ show c
  show (PlayerAttacked i d) = "PlayerAttacked " ++ show i ++ " " ++ show d
  show (MonsterAttacked i d) = "MonsterAttacked " ++ show i ++ " " ++ show d
  show (MonsterWoke i) = "MonsterWoke " ++ show i
  show (MonsterDied i) = "MonsterDied " ++ show i
  show (ItemPicked i) = "ItemPicked " ++ show i
  show (ItemUsed i) = "ItemUsed " ++ show i
  show (ItemDropped i) = "ItemDropped " ++ show i
  show (DoorOpened c) = "DoorOpened " ++ show c
  show (TrapTriggered k c) = "TrapTriggered " ++ show k ++ " " ++ show c
  show (LevelChanged d) = "LevelChanged " ++ show d
  show (PlayerLevelUp l) = "PlayerLevelUp " ++ show l
  show PlayerDied = "PlayerDied"
  show PlayerWon = "PlayerWon"

public export
record Outcome where
  constructor MkOutcome
  game : Game
  messages : List Message
  events : List Event
  turnConsumed : Bool

record Step where
  constructor MkStep
  game : Game
  events : List Event
  newMessages : List Message
  consumed : Bool
  wasHurt : Bool

||| Record that the player lost HP during this step.  The original marks
||| the hero as hurt inside `hurt()`, so a monster blow, trap or bolt
||| restarts the quiet-turn counter just like poison does.
markHurt : Step -> Step
markHurt st = { wasHurt := True } st

say : MessageKind -> Msg -> Step -> Step
say kind message st =
  let msg : Message
      msg = mkMessage st.game.turn kind message
      g : Game
      g = { messages := take 200 (msg :: st.game.messages) } st.game
  in { game := g, newMessages := msg :: st.newMessages } st

event : Event -> Step -> Step
event e st = { events := e :: st.events } st

consume : Step -> Step
consume st = { consumed := True } st

monsterAt : Level -> Coord -> Maybe Monster
monsterAt lvl c = find (\m => m.pos == c) lvl.monsters

monsterById : MonsterId -> Level -> Maybe Monster
monsterById i lvl = find (\m => m.id == i) lvl.monsters

||| True when a monster carries at least one magic item.  Magic detection
||| reveals those items at the monster's position, as the original does.
public export
monsterCarriesMagic : Game -> MonsterId -> Bool
monsterCarriesMagic g mid =
  any (\i => i.location == CarriedBy mid && isMagicalItem i) g.items

||| True when a scroll of scare monster lies on the given floor cell.  The
||| original keeps monsters from stepping onto such a cell, whether they
||| are chasing, fleeing or moving at random.
public export
scareScrollAt : Game -> Coord -> Bool
scareScrollAt g c =
  any (\i => i.kind == Scroll ScrollScareMonster
             && i.location == OnFloor g.depth c) g.items

||| A monster may walk onto floor, corridors, stairs and closed doors.
||| Opening a closed door is resolved in `chase`; secret and locked doors
||| stay closed to monsters.
monsterPassable : Tile -> Bool
monsterPassable t = walkable t || t == Door Closed

updateMonster : MonsterId -> (Monster -> Monster) -> Level -> Level
updateMonster i f lvl =
  { monsters := map (\m => if m.id == i then f m else m) lvl.monsters } lvl

removeMonster : MonsterId -> Level -> Level
removeMonster i lvl =
  { monsters := filter (\m => m.id /= i) lvl.monsters } lvl

||| A monster that acts or is attacked can no longer pass for an object.
revealMimicAt : MonsterId -> Level -> Level
revealMimicAt i lvl =
  updateMonster i
    (\m => { statuses := filter (\s => s.statusKind /= Mimicking) m.statuses } m)
    lvl

revealMimic : MonsterId -> Game -> Game
revealMimic i g = updateCurrentLevel (revealMimicAt i) g

itemAt : Game -> Coord -> Maybe Item
itemAt g c =
  find (\i => case i.location of
                OnFloor d p => d == g.depth && p == c
                InPack => False
                CarriedBy _ => False)
       g.items

trapAt : Level -> Coord -> Maybe Trap
trapAt lvl c = find (\t => t.pos == c) lvl.traps

setPlayer : Player -> Step -> Step
setPlayer p st = { game := { player := p } st.game } st

addKnown : ItemKind -> Game -> Game
addKnown k g =
  if elem k g.knownKinds
     then g
     else { knownKinds := k :: g.knownKinds } g

removePackItem : ItemId -> Game -> Game
removePackItem iid g =
  let p : Player
      p = { inventory := filter (/= iid) g.player.inventory } g.player
  in { items := filter (\i => i.id /= iid) g.items, player := p } g

addStatus : StatusKind -> Int32 -> Player -> Player
addStatus k turns p =
  { statuses := MkStatus k (max 1 turns)
                :: filter (\s => s.statusKind /= k) p.statuses } p

||| Healing potions cure the mind-affecting statuses named in the Rogue
||| Vade-Mecum: blindness, confusion and hallucination.
cureSenses : Player -> Player
cureSenses p =
  { statuses := filter (\s => s.statusKind /= Blinded
                           && s.statusKind /= Confused
                           && s.statusKind /= Hallucinating) p.statuses } p

||| A potion of see invisible also cures blindness in version 5.
cureBlindness : Player -> Player
cureBlindness p =
  { statuses := filter (\s => s.statusKind /= Blinded) p.statuses } p

directions : List Dir
directions = [N, NE, E, SE, S, SW, W, NW]

hasAmulet : Game -> Bool
hasAmulet g =
  any (\i => i.kind == Amulet && i.location == InPack) g.items

||| Apply direct damage and turn it into a death when HP reaches zero.
damagePlayer : DeathCause -> Int32 -> Step -> Step
damagePlayer cause dmg st =
  let g = st.game
      hp' = max 0 (g.player.hp - dmg)
      p : Player
      p = { hp := hp' } g.player
      g1 : Game
      g1 = { player := p } g
      st1 = say WarningMsg (TakeDamage dmg)
              ({ game := g1 } st)
  in if hp' <= 0
        then let g2 : Game
                 g2 = { over := Just (Dead cause) } g1
             in markHurt (event PlayerDied
                  (say WarningMsg (Die False cause)
                    ({ game := g2 } st1)))
        else markHurt st1

addLevelUpMessages : ExpResult -> Step -> Step
addLevelUpMessages er st =
  if er.levelsGained == 0
     then st
     else event (PlayerLevelUp er.player.level)
            (say SystemMsg (WelcomeLevel er.player.level)
                st)

||| Replace one item in the run-wide item list.
updateItem : ItemId -> (Item -> Item) -> Game -> Game
updateItem iid f g =
  { items := map (\i => if i.id == iid then f i else i) g.items } g

||| Drop everything a dead monster was carrying at its last position.
dropCarriedBy : MonsterId -> Coord -> Game -> Game
dropCarriedBy mid pos g =
  { items := map (\i => case i.location of
                          CarriedBy m => if m == mid
                                            then { location :=
                                                     OnFloor g.depth pos } i
                                            else i
                          _ => i)
                g.items } g

||| The derived weapon profile: damage dice, damage bonus (`enchant`) and
||| hit bonus (`hitBonus`).  Unarmed uses 1d4 with no bonus.
weaponStats : Item -> (Int32, Int32, Int32, Int32)
weaponStats it =
  case it.kind of
    Weapon w => let (d, s) = weaponDamage w in (d, s, it.hitBonus, it.enchant)
    _ => let (d, s) = unarmedDamage in (d, s, 0, 0)

recomputeWeapon : Game -> Game
recomputeWeapon g =
  case g.player.wielded of
    Nothing =>
      let (d, s) = unarmedDamage
          p : Player
          p = { weaponDice := d, weaponSides := s,
                weaponBonus := 0, weaponHitBonus := 0 } g.player
      in { player := p } g
    Just iid =>
      case findPackItem g iid of
        Just it =>
          let (d, s, hit, dmg) = weaponStats it
              p : Player
              p = { weaponDice := d, weaponSides := s,
                    weaponBonus := dmg, weaponHitBonus := hit } g.player
          in { player := p } g
        Nothing => g

recomputeArmor : Game -> Game
recomputeArmor g =
  case g.player.worn of
    Nothing => { player := { armor := 10 } g.player } g
    Just iid =>
      case findPackItem g iid of
        Just it =>
          case it.kind of
            Armor a =>
              let p : Player
                  p = { armor := armorValue a - it.enchant } g.player
              in { player := p } g
            _ => g
        Nothing => g

||| Ring increments are signed: a +2 ring has power 2, a -1 ring is
||| cursed and works against the wearer where applicable.
ringPower : Item -> Int32
ringPower i = i.enchant

ringStats : Game -> (Int32, Int32, Int32, Int32)
ringStats g =
  foldl add (0, 0, 0, 0) (catMaybes [g.player.leftRing, g.player.rightRing])
  where
    add : (Int32, Int32, Int32, Int32) -> ItemId
        -> (Int32, Int32, Int32, Int32)
    add (a, d, acc, s) iid =
      case find (\i => i.id == iid) g.items of
        Just it =>
          case it.kind of
            Ring RingProtection => (a + ringPower it, d, acc, s)
            Ring RingIncreaseDamage => (a, d + ringPower it, acc, s)
            Ring RingDexterity => (a, d, acc + ringPower it, s)
            Ring RingAddStrength => (a, d, acc, s + ringPower it)
            _ => (a, d, acc, s)
        Nothing => (a, d, acc, s)

recomputeRings : Game -> Game
recomputeRings g =
  let (a, d, acc, s) = ringStats g
      p : Player
      p = { ringArmor := a, ringDamage := d,
            ringAccuracy := acc, ringStrength := s } g.player
  in { player := p } g

||| Apply one point of rust to the worn armor, honouring protection and
||| the ring of maintain armor.  The caller supplies the narrative lead.
rustPlayerArmor : RustSource -> Step -> Step
rustPlayerArmor src st =
  case st.game.player.worn of
    Nothing => say WarningMsg (ArmorUnaffected src) st
    Just iid =>
      case findPackItem st.game iid of
        Nothing => say WarningMsg (ArmorUnaffected src) st
        Just it =>
          if it.protected || hasRing RingMaintainArmor st.game
             then say ItemMsg ArmorProtected st
             else let g1 : Game
                      g1 = updateItem iid
                             (\i => { enchant := i.enchant - 1 } i) st.game
                      g2 : Game
                      g2 = recomputeArmor g1
                  in say WarningMsg
                       (ArmorWeakens src (itemDisplayNameIn g2 it))
                       ({ game := g2 } st)

fullMapBits : Bitset
fullMapBits =
  foldl (\bs, c => setBit c.x c.y bs) empty
    [MkCoord x y | y <- range 0 21, x <- range 0 79]

revealMap : Game -> Game
revealMap g =
  updateCurrentLevel
    (\l => { explored := fullMapBits
           , traps := map (\t => { revealed := True } t) l.traps
           } l) g

roomAt : Level -> Coord -> Maybe Room
roomAt lvl (MkCoord x y) =
  find (\r => x >= r.x && x < r.x + r.w && y >= r.y && y < r.y + r.h)
       lvl.rooms

||| Remember the room the player is standing in, keeping the last one when
||| they step into a corridor or onto a door.  The original `proom` works
||| the same way: `enter_room` updates it, but leaving a room does not
||| clear it.  Level changes reset it first so a room from the old floor
||| cannot leak into the new one.
rememberRoom : Game -> Game
rememberRoom g =
  case roomAt (currentLevel g) g.player.pos of
    Just r => { previousRoom := Just r } g
    Nothing => g

isDoorAt : Level -> Coord -> Bool
isDoorAt lvl c =
  case tileAt lvl.tiles c of
    Just (Door _) => True
    _ => False

||| A wand of light maps only the room the player is standing in, including
||| its wall border.  In a corridor there is no room to light.
revealRoom : Game -> Game
revealRoom g =
  case roomAt (currentLevel g) g.player.pos of
    Nothing => g
    Just r =>
      let lit = [MkCoord x y | x <- range (r.x - 1) (r.x + r.w),
                               y <- range (r.y - 1) (r.y + r.h),
                               inBounds (MkCoord x y)]
          explored' = foldl (\bs, c => setBit c.x c.y bs)
                            (currentLevel g).explored lit
      in updateCurrentLevel (\l => { explored := explored' } l) g

visibleMonsters : Game -> List Monster
visibleMonsters g =
  filter (\m => getBit m.pos.x m.pos.y g.visible)
         (currentLevel g).monsters

monsterHasStatus : StatusKind -> Monster -> Bool
monsterHasStatus k m = any (\s => s.statusKind == k) m.statuses

addMonsterStatus : StatusKind -> Int32 -> Monster -> Monster
addMonsterStatus k turns m =
  { statuses := MkStatus k (max 1 turns)
                :: filter (\s => s.statusKind /= k) m.statuses } m

||| Aggravation wakes sleeping monsters and sends them after the player.
||| The original `aggravate()` calls `runto()`, which also clears the
||| monster's `ISHELD` flag, so a held monster starts running again.
aggravateMonster : Monster -> Monster
aggravateMonster m =
  { state := Chasing
  , statuses := filter (\s => s.statusKind /= Sleeping
                              && s.statusKind /= Held) m.statuses } m

||| The monster half of the original `runto()`: set `ISRUN` and clear
||| `ISHELD`, so the target runs after the player even if it was frozen.
runtoMonster : Monster -> Monster
runtoMonster m =
  { state := Chasing
  , statuses := filter (\s => s.statusKind /= Held) m.statuses } m

tickMonsterStatuses : Monster -> Monster
tickMonsterStatuses m =
  { statuses := mapMaybe tickOne m.statuses } m
  where
    tickOne : Status -> Maybe Status
    tickOne s =
      if s.statusKind == Mimicking || s.statusKind == Cancelled
         || s.statusKind == Held
         || (s.statusKind == Confused && s.remaining <= 0)
         then Just s
         else if s.remaining > 1
                 then Just ({ remaining := s.remaining - 1 } s)
                 else Nothing

||| Map a unit delta back to a direction.  `delta` is injective, so every
||| step of a reflected bolt can be represented as a normal `Dir`.
dirOfDelta : Int32 -> Int32 -> Maybe Dir
dirOfDelta 0 (-1) = Just N
dirOfDelta 1 (-1) = Just NE
dirOfDelta 1 0 = Just E
dirOfDelta 1 1 = Just SE
dirOfDelta 0 1 = Just S
dirOfDelta (-1) 1 = Just SW
dirOfDelta (-1) 0 = Just W
dirOfDelta (-1) (-1) = Just NW
dirOfDelta _ _ = Nothing

||| A bolt bounces off walls, so its cells are not always a straight line.
||| lambda-rogue has a single rock tile for every wall, so the wall face is
||| read from the two orthogonal neighbours of the cell in front of the
||| bolt: a blocked horizontal neighbour flips the horizontal component, a
||| blocked vertical neighbour flips the vertical component, and a corner
||| flips both.  Closed and locked doors stop a bolt instead of reflecting
||| it.  The bolt keeps the original eight-cell range, counting each bounce
||| as one step.  A bolt that comes back to the player adds the player's
||| square as its last cell, so callers can tell that it hit the player.
beamCells : Game -> Dir -> List Coord
beamCells g d0 = go 1 d0 g.player.pos
  where
    lvl : Level
    lvl = currentLevel g

    barrier : Coord -> Bool
    barrier c =
      case tileAt lvl.tiles c of
        Just Rock => True
        Just (Door Secret) => True
        _ => False

    reflect : Coord -> Dir -> Maybe Dir
    reflect p d =
      let dl = delta d
          flipsX = barrier (MkCoord (p.x + dl.x) p.y)
          flipsY = barrier (MkCoord p.x (p.y + dl.y))
          reverseBoth = not flipsX && not flipsY
          dx = if flipsX || reverseBoth then -dl.x else dl.x
          dy = if flipsY || reverseBoth then -dl.y else dl.y
      in dirOfDelta dx dy

    go : Int32 -> Dir -> Coord -> List Coord
    go n d p =
      if n > 8
         then []
         else let dl = delta d
                  next = MkCoord (p.x + dl.x) (p.y + dl.y)
              in if next == g.player.pos
                    then [next]
                    else case tileAt lvl.tiles next of
                           Nothing => []
                           Just t =>
                             if walkable t
                                then next :: go (n + 1) d next
                                else if barrier next
                                        then case reflect p d of
                                               Nothing => []
                                               Just d' =>
                                                 -- A bolt that reverses on the
                                                 -- player's own square has
                                                 -- nowhere left to go; it hits
                                                 -- the player on the way back.
                                                 if p == g.player.pos
                                                    && delta d' ==
                                                         MkCoord (-dl.x) (-dl.y)
                                                    then [p]
                                                    else go (n + 1) d' p
                                        else []

beamTarget : Game -> Dir -> Maybe (Coord, Monster)
beamTarget g d = go (beamCells g d)
  where
    go : List Coord -> Maybe (Coord, Monster)
    go [] = Nothing
    go (c :: cs) =
      case monsterAt (currentLevel g) c of
        Just m => Just (c, m)
        Nothing => go cs

||| Every monster on the beam, in the order the beam meets them.  A
||| saving throw lets a bolt pass through the first monster, so the
||| effect needs the whole line, not just the first target.
beamTargets : Game -> Dir -> List (Coord, Monster)
beamTargets g d = mapMaybe pick (beamCells g d)
  where
    pick : Coord -> Maybe (Coord, Monster)
    pick c =
      case monsterAt (currentLevel g) c of
        Just m => Just (c, m)
        Nothing => Nothing

||| Clear the player's hold.  The original `ISHELD` flag is shared by
||| every hold source, so a single release frees the player completely.
clearPlayerHold : Game -> Game
clearPlayerHold g =
  { flytrapHold := False
  , player :=
      { statuses := filter (\s => s.statusKind /= Held)
                           g.player.statuses
      } g.player
  } g

||| The original clears `vf_hit` and releases the player's hold when a
||| venus flytrap dies.  The hold flag is shared with other sources, so
||| every `Held` status is cleared just as the original `ISHELD` is.
releaseFlytrap : Monster -> Game -> Game
releaseFlytrap m g =
  if m.kind == VenusFlytrap
     then { vfHits := 0 } (clearPlayerHold g)
     else g

||| A wand beam that hits a venus flytrap frees the player without
||| resetting the flytrap damage counter.  The original does this before
||| applying polymorph, teleport away or cancellation.
releaseFlytrapBeam : Monster -> Game -> Game
releaseFlytrapBeam m g =
  if m.kind == VenusFlytrap then clearPlayerHold g else g

damageMonster : Monster -> Int32 -> AttackLead -> Step -> Step
damageMonster m dmg lead st =
  let g = st.game
      lvl = currentLevel g
      dmg' = max 1 dmg
      hp' = m.hp - dmg'
  in if hp' <= 0
        then let lvl' : Level
                 lvl' = removeMonster m.id lvl
                 g1 : Game
                 g1 = updateCurrentLevel (const lvl') g
                 g1r : Game
                 g1r = releaseFlytrap m g1
                 g1d : Game
                 g1d = dropCarriedBy m.id m.pos g1r
                 spec = monsterSpec m.kind
                 er = gainExperience g1d.player
                                   (monsterExpGain spec m.maxHp) g1d.rng
                 g2 : Game
                 g2 = { player := er.player, rng := er.rng } g1d
                 st1 = event (MonsterDied m.id)
                         (say CombatMsg
                           (KillMonster lead m.kind)
                           ({ game := g2 } st))
             in addLevelUpMessages er st1
        else let lvl' : Level
                 lvl' = revealMimicAt m.id
                          (updateMonster m.id
                            (\mm => { hp := hp', statuses := m.statuses
                                    , state := m.state } mm)
                            lvl)
                 g1 : Game
                 g1 = updateCurrentLevel (const lvl') g
             in event (PlayerAttacked m.id dmg')
                  (say CombatMsg
                    (MonsterTakesDamage lead m.kind dmg')
                    ({ game := g1 } st))

identifyFirst : (ItemKind -> Bool) -> Game -> (Game, Maybe Item)
identifyFirst p g =
  case find (\i => i.location == InPack && p i.kind
                   && not (itemKnown g.knownKinds i))
            (packItems g) of
    Nothing => (g, Nothing)
    Just i => (addKnown i.kind g, Just i)

teleportMonster : Monster -> Step -> Step
teleportMonster m st =
  let g = st.game
      lvl = currentLevel g
      cells = filter (\c => c /= g.player.pos
                            && isNothing (monsterAt lvl c)
                            && maybe False walkable (tileAt lvl.tiles c))
                     (allWalkableCells lvl.tiles)
      (targetOpt, rng') = pick cells g.rng
  in case targetOpt of
       Nothing => say WarningMsg MonsterResists st
       Just target =>
         let lvl' : Level
             lvl' = updateMonster m.id
                      (\mm => { pos := target, state := Chasing } mm) lvl
             g' : Game
             g' = { rng := rng' }
                    (updateCurrentLevel (const lvl') g)
         in say SystemMsg (MonsterVanishes m.kind)
              ({ game := g' } st)

public export
createMonsterCells : Game -> List Coord
createMonsterCells g =
  let lvl = currentLevel g
      p = g.player.pos
      around = [MkCoord (p.x + dx) (p.y + dy)
               | dy <- [-1, 0, 1], dx <- [-1, 0, 1],
                 not (dx == 0 && dy == 0)]
  in filter (\c => inBounds c
                   && (case tileAt lvl.tiles c of
                         Just t => monsterPassable t
                         Nothing => False)
                   && isNothing (monsterAt lvl c)
                   && not (scareScrollAt g c))
            around

||| The original `S_CREATE` uses reservoir sampling over the eight
||| neighbours: the i-th candidate replaces the current choice when
||| `rnd(i)` is zero.  A cell with a scare-monster scroll never enters the
||| list, so it consumes no roll.
chooseCreateCell : List Coord -> Rng -> (Maybe Coord, Rng)
chooseCreateCell cs g0 = go 1 Nothing cs g0
  where
    go : Int32 -> Maybe Coord -> List Coord -> Rng
      -> (Maybe Coord, Rng)
    go _ best [] g = (best, g)
    go i best (c :: rest) g =
      let (v, g') = uniform (cast i) g
      in go (i + 1) (if v == 0 then Just c else best) rest g'

createMonsterNear : Step -> Step
createMonsterNear st =
  let g = st.game
      lvl = currentLevel g
      (coordOpt, g1) = chooseCreateCell (createMonsterCells g) g.rng
  in case coordOpt of
       Nothing => say WarningMsg FaintCry st
       Just c =>
         let (kindOpt, g2) = pick (spawnPool g.depth) g1
         in case kindOpt of
              Nothing => say WarningMsg FaintCry st
              Just kind =>
                let spec = monsterSpec kind
                    (hp, g3) = rollMonsterHp spec g2
                    -- `new_monster` copies the template flags without
                    -- `ISRUN`; only the aggravate ring starts it running.
                    state : MonsterState
                    state = if hasRing RingAggravateMonster g
                               then Chasing
                               else Asleep
                    -- A new xeroc starts disguised, as in `new_monster`.
                    statuses : List Status
                    statuses = if hasAbility MimicObject kind
                                  then [MkStatus Mimicking 1]
                                  else []
                    m : Monster
                    m = MkMonster g.nextMonsterId kind c hp hp state
                                   statuses
                    lvl' : Level
                    lvl' = { monsters := lvl.monsters ++ [m] } lvl
                    g' : Game
                    g' = { rng := g3
                         , nextMonsterId := g.nextMonsterId + 1 }
                           (updateCurrentLevel (const lvl') g)
                in say SystemMsg (MonsterAppears kind)
                     ({ game := g' } st)

clearConfuseNext : Player -> Player
clearConfuseNext p =
  { statuses := filter (\s => s.statusKind /= ConfuseNext) p.statuses } p

||| Consume the scroll-of-confuse-monster charge on a successful hit.
||| The original `fight.c` sets `ISHUH` on the target and clears
||| `CANHUH`; it does this for melee and thrown-weapon hits alike.
||| The original monster `ISHUH` flag has no timer.  A remaining count of
||| zero is the sentinel for that permanent confusion; `tickMonsterStatuses`
||| leaves it alone, and `chase.c` clears it on a 1-in-20 roll during a
||| random move.
applyConfuseNext : Monster -> Player -> (Monster, Player)
applyConfuseNext m p =
  if hasStatus ConfuseNext p
     then ({ statuses := MkStatus Confused 0
                            :: filter (\s => s.statusKind /= Confused)
                                      m.statuses } m
          , clearConfuseNext p)
     else (m, p)

clearMonsterConfused : MonsterId -> Game -> Game
clearMonsterConfused mid g =
  updateCurrentLevel
    (\lvl => updateMonster mid
               (\m => { statuses := filter
                                      (\s => s.statusKind /= Confused)
                                      m.statuses } m)
               lvl)
    g

attackMonster : Monster -> Step -> Step
attackMonster m st =
  let g = st.game
      (result, rng') = playerAttack g.player m g.rng
      -- The original `fight()` calls `runto()` before it resolves the
      -- blow, so even a miss starts the target running and clears its
      -- hold.
      mR = runtoMonster m
      lvl0 = currentLevel g
      lvlR : Level
      lvlR = updateMonster m.id (const mR) lvl0
      g0 : Game
      g0 = updateCurrentLevel (const lvlR) g
      g1 : Game
      g1 = { rng := rng' } g0
      lvl = currentLevel g1
  in case result of
       Miss =>
         event (PlayerAttacked m.id 0)
           (consume (say CombatMsg (MissMonster m.kind)
                       ({ game := revealMimic m.id g1 } st)))
       Hit dmg =>
         let confuse = hasStatus ConfuseNext g1.player
             (m', player') = applyConfuseNext mR g1.player
             hp' = mR.hp - dmg
             lvl' : Level
             lvl' = updateMonster m.id
                      (\mm => { hp := hp', statuses := m'.statuses } mm) lvl
             g2 : Game
             g2 = { player := player' }
                    (updateCurrentLevel (const lvl') g1)
             stHit = say CombatMsg
                       (HitMonster m.kind dmg confuse)
                       ({ game := revealMimic m.id g2 } st)
         in event (PlayerAttacked m.id dmg)
              (consume (if confuse
                          then say ItemMsg (StatusExpires ConfuseNext) stHit
                          else stHit))
       Killed dmg =>
         let confuse = hasStatus ConfuseNext g1.player
             lvl' : Level
             lvl' = removeMonster m.id lvl
             g2 : Game
             g2 = updateCurrentLevel (const lvl') g1
             g2r : Game
             g2r = releaseFlytrap m g2
             g2d : Game
             g2d = dropCarriedBy m.id m.pos g2r
             spec = monsterSpec m.kind
             er = gainExperience g2d.player
                               (monsterExpGain spec m.maxHp) g2d.rng
             player' : Player
             player' = if confuse
                          then clearConfuseNext er.player
                          else er.player
             g3 : Game
             g3 = { player := player', rng := er.rng } g2d
             st0 : Step
             st0 = if confuse
                      then say ItemMsg (StatusExpires ConfuseNext) st
                      else st
             st1 = event (MonsterDied m.id)
                     (consume (say CombatMsg
                       (KillMonsterPlain m.kind)
                       ({ game := g3 } st0)))
         in addLevelUpMessages er st1

openDoor : Coord -> Step -> Step
openDoor c st =
  let g = st.game
      lvl = currentLevel g
      message = case tileAt lvl.tiles c of
                  Just (Door Secret) => FoundSecretDoor
                  _ => OpenDoor
      lvl' : Level
      lvl' = { tiles := setTile c (Door Open) lvl.tiles } lvl
      g' : Game
      g' = updateCurrentLevel (const lvl') g
  in event (DoorOpened c)
       (consume (say SystemMsg message ({ game := g' } st)))

trapDamageWith : TrapKind -> Int32 -> Step -> Step
trapDamageWith kind dmg st =
  let g = st.game
      hp' = max 0 (g.player.hp - dmg)
      player' : Player
      player' = { hp := hp' } g.player
      g1 : Game
      g1 = { player := player' } g
      hit = say WarningMsg (TakeDamage dmg) ({ game := g1 } st)
  in if hp' <= 0
       then let g2 : Game
                g2 = { over := Just (Dead (KilledByTrap kind)) } g1
            in markHurt (event PlayerDied
                 (say WarningMsg (Die True (KilledByTrap kind))
                   ({ game := g2 } st)))
       else markHurt hit

trapDamage : TrapKind -> Int32 -> Int32 -> Step -> Step
trapDamage kind n sides st =
  let (dmg, rng') = roll n sides st.game.rng
      g : Game
      g = { rng := rng' } st.game
  in trapDamageWith kind dmg ({ game := g } st)

||| Arrow and dart traps print only their own hit or kill sentence, as the
||| original does.  They do not add the generic "You take N damage." line.
trapStrike : TrapKind -> Msg -> Msg -> Int32 -> Step -> Step
trapStrike kind hitMsg killMsg dmg st =
  let g = st.game
      hp' = max 0 (g.player.hp - dmg)
      player' : Player
      player' = { hp := hp' } g.player
      g1 : Game
      g1 = { player := player' } g
  in if hp' <= 0
       then let g2 : Game
                g2 = { over := Just (Dead (KilledByTrap kind)) } g1
            in markHurt (event PlayerDied
                 (say WarningMsg killMsg ({ game := g2 } st)))
       else markHurt (say WarningMsg hitMsg ({ game := g1 } st))

||| An arrow trap uses `swing(level - 1, armor, 1)`.  A miss drops one
||| arrow on the floor; a hit deals 1d6 damage.
arrowTrap : Step -> Step
arrowTrap st =
  let g = st.game
      p = g.player
      (hit, rng1) = swing (p.level - 1) (playerArmorClass p) 1 g.rng
      g1 : Game
      g1 = { rng := rng1 } g
  in if not hit
       then let arrow = newItem g1.nextItemId (Weapon Arrow)
                               (OnFloor g1.depth p.pos)
                g2 : Game
                g2 = { items := g1.items ++ [arrow]
                     , nextItemId := g1.nextItemId + 1 } g1
            in say WarningMsg ArrowShootsPast ({ game := g2 } st)
       else let (dmg, rng2) = roll 1 6 g1.rng
                g2 : Game
                g2 = { rng := rng2 } g1
            in trapStrike ArrowTrap ArrowShot ArrowKilledYou dmg
                 ({ game := g2 } st)

||| A dart trap uses `swing(level + 1, armor, 1)`.  A miss leaves
||| nothing behind; a hit deals 1d4 damage and poisons the player unless
||| a sustain-strength ring or a successful save prevents it.
dartTrap : Step -> Step
dartTrap st =
  let g = st.game
      p = g.player
      (hit, rng1) = swing (p.level + 1) (playerArmorClass p) 1 g.rng
      g1 : Game
      g1 = { rng := rng1 } g
  in if not hit
       then say WarningMsg DartWhizzesBy ({ game := g1 } st)
       else let (dmg, rng2) = roll 1 4 g1.rng
                g2 : Game
                g2 = { rng := rng2 } g1
                st1 : Step
                st1 = trapStrike DartTrap DartHits DartKilledYou dmg
                        ({ game := g2 } st)
            in if isJust st1.game.over
                  then st1
                  else if hasRing RingSustainStrength st1.game
                          then say WarningMsg StrengthHolds st1
                          else let (saved, rng3) = roll 1 20 st1.game.rng
                                   need = 14
                                          - st1.game.player.level `div` 2
                                   g3 : Game
                                   g3 = { rng := rng3 } st1.game
                               in if saved >= need
                                    then ({ game := g3 } st1)
                                    else let p' : Player
                                             p' = { strength :=
                                                      max 0
                                                        (st1.game.player.strength
                                                           - 1) }
                                                    st1.game.player
                                             g4 : Game
                                             g4 = { player := p' } g3
                                         in say WarningMsg FeelWeaker
                                              ({ game := g4 } st1)

teleportPlayer : Step -> Step
teleportPlayer st =
  let g = st.game
      lvl = currentLevel g
      cells = filter (\c => c /= g.player.pos
                            && isNothing (monsterAt lvl c))
                     (allWalkableCells lvl.tiles)
      (targetOpt, rng') = pick cells g.rng
  in case targetOpt of
       Nothing => say WarningMsg TeleportFizzles st
       Just target =>
         let player' : Player
             player' = { pos := target } g.player
             g' : Game
             g' = rememberRoom ({ rng := rng', player := player' } g)
         in say SystemMsg (Teleported target)
              ({ game := g' } st)

descendLevel : Step -> Step
descendLevel st =
  let g = st.game
  in if g.depth >= 26
       then say WarningMsg CannotDescend st
       else case find (\l => l.depth == g.depth + 1) g.levels of
              Just existing =>
                let rest = filter (\l => l.depth /= existing.depth) g.levels
                    start = fromMaybe g.player.pos existing.upStairs
                    player' : Player
                    player' = { pos := start } g.player
                    g' : Game
                    g' = { depth := g.depth + 1
                         , levels := existing :: rest
                         , player := player'
                         , previousRoom := Nothing
                         } g
                    g'' : Game
                    g'' = rememberRoom (clearPlayerHold g')
                in event (LevelChanged g''.depth)
                     (consume (say SystemMsg
                       (DescendLevel g''.depth)
                       ({ game := g'' } st)))
              Nothing =>
                let gen = generateLevelWithFood (g.depth + 1) g.nextMonsterId
                                        g.nextItemId g.noFood g.rng
                    -- `new_monster` calls `runto()` when the aggravate ring
                    -- is worn, so a freshly generated floor's monsters also
                    -- start running.
                    lvl0 : Level
                    lvl0 = if hasRing RingAggravateMonster g
                              then { monsters := map aggravateMonster
                                                        gen.level.monsters }
                                     gen.level
                              else gen.level
                    start = fromMaybe (MkCoord 1 1) gen.level.upStairs
                    player' : Player
                    player' = { pos := start } g.player
                    g' : Game
                    g' = { depth := g.depth + 1
                         , noFood := gen.noFood
                         , levels := lvl0 :: g.levels
                         , items := g.items ++ gen.items
                         , rng := gen.rng
                         , nextMonsterId := gen.nextMonsterId
                         , nextItemId := gen.nextItemId
                         , player := player'
                         , previousRoom := Nothing
                         } g
                    g'' : Game
                    g'' = rememberRoom (clearPlayerHold g')
                in event (LevelChanged g''.depth)
                     (consume (say SystemMsg
                       (DescendLevel g''.depth)
                       ({ game := g'' } st)))

winGame : Step -> Step
winGame st =
  let g : Game
      g = { over := Just Won } st.game
  in event PlayerWon
       (say StoryMsg WinGame
         ({ game := g } st))

ascendLevel : Step -> Step
ascendLevel st =
  let g = st.game
  in if not (hasAmulet g)
        then say WarningMsg CannotReturn st
        else if g.depth <= 1
                then consume (winGame st)
                else case find (\l => l.depth == g.depth - 1) g.levels of
                       Just target =>
                         let current = currentLevel g
                             rest = filter (\l => l.depth /= target.depth) g.levels
                             others = filter (\l => l.depth /= current.depth) rest
                             levels' = target :: (others ++ [current])
                             start = fromMaybe g.player.pos target.downStairs
                             player' : Player
                             player' = { pos := start } g.player
                             g' : Game
                             g' = { depth := g.depth - 1
                                  , levels := levels'
                                  , player := player'
                                  , previousRoom := Nothing
                                  } g
                             g'' : Game
                             g'' = rememberRoom (clearPlayerHold g')
                             st1 = event (LevelChanged g''.depth)
                                     (consume (say SystemMsg
                                       (AscendLevel g''.depth)
                                       ({ game := g'' } st)))
                         in st1
                       Nothing => say WarningMsg WayUpBlocked st

mysteriousTrap : Step -> Step
mysteriousTrap st =
  let (choice, rng1) = uniform 11 st.game.rng
      outcome : (Msg, Rng)
      outcome =
        case choice of
          0 => (MysteriousParallelDimension, rng1)
          1 => let (c, g) = uniform 27 rng1
               in (MysteriousLight (rainbowColor c), g)
          2 => (MysteriousNeckSting, rng1)
          3 => (MysteriousSwirl, rng1)
          4 => let (c, g) = uniform 27 rng1
               in (MysteriousFlash (rainbowColor c), g)
          5 => (MysteriousSpike, rng1)
          6 => let (c, g) = uniform 27 rng1
               in (MysteriousSparks (rainbowColor c), g)
          7 => (MysteriousThirsty, rng1)
          8 => (MysteriousTimeSpeed, rng1)
          9 => (MysteriousTimeSlow, rng1)
          _ => let (c, g) = uniform 27 rng1
               in (MysteriousPackTurns (rainbowColor c), g)
      message : Msg
      message = fst outcome
      g2 : Game
      g2 = { rng := snd outcome } st.game
  in say SystemMsg message ({ game := g2 } st)

applyTrap : Trap -> Step -> Step
applyTrap trap st =
  case trap.kind of
    TrapDoor =>
      let st1 = say SystemMsg FellIntoPit st
      in if st.game.depth < 26
            then descendLevel st1
            else trapDamage TrapDoor 1 6 st1
    ArrowTrap => arrowTrap st
    DartTrap => dartTrap st
    Bear =>
      say WarningMsg BearTrap
        (setPlayer (addStatus Held 4 st.game.player) st)
    Teleport => teleportPlayer st
    Sleep =>
      say WarningMsg SleepingGas
        (setPlayer (addStatus Sleeping 6 st.game.player) st)
    Rust => rustPlayerArmor RustTrap (say SystemMsg RustWater st)
    Mysterious => mysteriousTrap st

triggerTrap : Coord -> Step -> Step
triggerTrap c st =
  let lvl = currentLevel st.game
  in case find (\t => t.pos == c && not t.revealed) lvl.traps of
       Nothing => st
       Just trap =>
         if hasStatus Levitated st.game.player
            then say SystemMsg FloatOverTrap st
            else let lvl' : Level
                     lvl' = { traps := map (\t : Trap =>
                                              if t.pos == c
                                                 then { revealed := True } t
                                                 else t)
                                         lvl.traps } lvl
                     g' : Game
                     g' = updateCurrentLevel (const lvl') st.game
                     st1 = event (TrapTriggered trap.kind c)
                             ({ game := g' } st)
                 in applyTrap trap st1

||| Searching is less reliable when blind or hallucinating, mirroring the
||| original's increased denominator (`rnd(2 + probinc)`).
searchPenalty : Player -> Bits64
searchPenalty p =
  let blind = if hasStatus Blinded p then 2 else 0
      hallucinating = if hasStatus Hallucinating p then 3 else 0
  in cast (blind + hallucinating)

trapFoundMessage : TrapKind -> String
trapFoundMessage TrapDoor = "You found a trapdoor."
trapFoundMessage ArrowTrap = "You found an arrow trap."
trapFoundMessage Sleep = "You found a sleeping gas trap."
trapFoundMessage Bear = "You found a bear trap."
trapFoundMessage Teleport = "You found a teleport trap."
trapFoundMessage DartTrap = "You found a dart trap."
trapFoundMessage Rust = "You found a rust trap."
trapFoundMessage Mysterious = "You found a mysterious trap."

revealTrapAt : Coord -> Game -> Game
revealTrapAt c g =
  let lvl = currentLevel g
      lvl' : Level
      lvl' = { traps := map (\t : Trap =>
                               if t.pos == c
                                  then { revealed := True } t
                                  else t)
                          lvl.traps } lvl
  in updateCurrentLevel (const lvl') g

||| Searching a secret door turns it into a closed door, exactly as if the
||| door had been generated normally.  The player then opens it by walking
||| into it.
revealSecretDoorAt : Coord -> Game -> Game
revealSecretDoorAt c g =
  let lvl = currentLevel g
      lvl' : Level
      lvl' = { tiles := setTile c (Door Closed) lvl.tiles } lvl
  in updateCurrentLevel (const lvl') g

||| Search the eight neighbouring cells for secret doors.  The original
||| rolls `rnd(5 + probinc)`, so a secret door is harder to find than a
||| trap (`rnd(2 + probinc)`), and blindness or hallucination lowers the
||| chance further.
searchDoors : Step -> (Step, Bool)
searchDoors st0 =
  let around = map (\d => add st0.game.player.pos (delta d)) directions
      bound = the Bits64 5 + searchPenalty st0.game.player
      visit : (Step, Bool) -> Coord -> (Step, Bool)
      visit (st, found) c =
        case tileAt (currentLevel st.game).tiles c of
          Just (Door Secret) =>
            let (roll', rng') = uniform bound st.game.rng
                st1 : Step
                st1 = { game := { rng := rng' } st.game } st
            in if roll' == 0
                  then (say SystemMsg FoundSecretDoor
                          ({ game := revealSecretDoorAt c st1.game } st1), True)
                  else (st1, found)
          _ => (st, found)
  in foldl visit (st0, False) around

||| Search the eight neighbouring cells.  Each unrevealed trap is found
||| with probability 1/2 (1/4 when blind, lower still when hallucinating).
||| A found trap becomes visible; secret doors are handled separately.
searchTraps : Step -> (Step, Bool)
searchTraps st0 =
  let around = map (\d => add st0.game.player.pos (delta d)) directions
      bound = the Bits64 2 + searchPenalty st0.game.player
      visit : (Step, Bool) -> Trap -> (Step, Bool)
      visit (st, found) t =
        if t.revealed || not (elem t.pos around)
           then (st, found)
           else let (roll', rng') = uniform bound st.game.rng
                    st1 : Step
                    st1 = { game := { rng := rng' } st.game } st
                in if roll' == 0
                      then let g' = revealTrapAt t.pos st1.game
                               message = if hasStatus Hallucinating st1.game.player
                                            then FoundTrapUnknown
                                            else FoundTrap t.kind
                           in (say SystemMsg message ({ game := g' } st1), True)
                      else (st1, found)
  in foldl visit (st0, False) (currentLevel st0.game).traps

searchArea : Step -> Step
searchArea st =
  let (st1, foundDoor) = searchDoors st
      (st2, foundTrap) = searchTraps st1
  in consume (if foundDoor || foundTrap
                 then st2
                 else say SystemMsg SearchNothing st2)

playerMove : Dir -> Step -> Step
playerMove d st =
  let g0 = st.game
      (d', rng') =
        if hasStatus Confused g0.player
           then let (chosen, r) = pick directions g0.rng
                in (fromMaybe d chosen, r)
           else (d, g0.rng)
      g : Game
      g = { rng := rng' } g0
      st0 : Step
      st0 = { game := g } st
      target = add g.player.pos (delta d')
      lvl = currentLevel g
  in if (hasStatus Held g.player || g.flytrapHold)
        && isNothing (monsterAt lvl target)
        then consume (say WarningMsg HeldInPlace st0)
        else if not (inBounds target)
                then say WarningMsg WallThere st0
                else case tileAt lvl.tiles target of
                       Nothing => say WarningMsg WallThere st0
                       Just (Door Locked) =>
                         say WarningMsg DoorLocked st0
                       Just t =>
                         if openable t
                            then openDoor target st0
                            else if not (walkable t)
                                    then say WarningMsg WallThere st0
                                    else case monsterAt lvl target of
                                           Just m => attackMonster m st0
                                           Nothing =>
                                             let player' : Player
                                                 player' = { pos := target } g.player
                                                 g' : Game
                                                 g' = rememberRoom
                                                        ({ player := player' } g)
                                                 st1 = event (PlayerMoved target)
                                                         (consume ({ game := g' } st0))
                                             in triggerTrap target st1

stairsAction : StairDir -> Step -> Step
stairsAction dir st =
  if hasStatus Levitated st.game.player
     then say WarningMsg CannotUseStairsLevitating st
     else let g = st.game
              lvl = currentLevel g
          in case tileAt lvl.tiles g.player.pos of
               Just (Stairs d) =>
                 if d == dir
                    then case dir of
                           Down => descendLevel st
                           Up => ascendLevel st
                    else say WarningMsg (NotOnStairs dir) st
               _ => say WarningMsg (NotOnStairs dir) st

||| Missiles that come in stacks (arrows, darts, shuriken).
isStackable : Item -> Bool
isStackable it =
  case it.kind of
    Weapon w => isMissileStack w
    _ => False

||| The stack in the pack that a picked-up missile joins: the same kind
||| with the same bonuses and curse.  (The original keeps a group number
||| per stack; matching the make is the same for missiles that were never
||| changed apart.)
stackTarget : Game -> Item -> Maybe Item
stackTarget g it =
  if not (isStackable it) then Nothing
  else find (\i => i.kind == it.kind && i.enchant == it.enchant
                   && i.hitBonus == it.hitBonus && i.cursed == it.cursed)
            (packItems g)

pickUp : Step -> Step
pickUp st =
  if hasStatus Levitated st.game.player
     then say WarningMsg CannotPickUpLevitating st
     else case itemAt st.game st.game.player.pos of
       Nothing => say WarningMsg NothingHere st
       Just it =>
         case it.kind of
           Gold =>
             let g = st.game
                 items' : List Item
                 items' = filter (\i => i.id /= it.id) g.items
                 player' : Player
                 player' = { gold := g.player.gold + it.count } g.player
                 g' : Game
                 g' = { items := items', player := player' } g
             in event (ItemPicked it.id)
                  (consume (say ItemMsg
                    (PickUpGold it.count)
                    ({ game := g' } st)))
           _ =>
             if it.kind == Scroll ScrollScareMonster && itemFound it.id st.game
                then let g = st.game
                         items' : List Item
                         items' = filter (\i => i.id /= it.id) g.items
                         g' : Game
                         g' = { items := items' } g
                     in consume (say ItemMsg ScrollTurnsToDust
                          ({ game := g' } st))
                else case stackTarget st.game it of
                  Just tgt =>
                    -- Missiles of the same make join the stack already in
                    -- the pack and take no new slot.
                    let g = st.game
                        items' : List Item
                        items' = mapMaybe (\i => if i.id == it.id then Nothing
                                                 else if i.id == tgt.id
                                                   then Just (the Item ({ count := tgt.count + it.count } i))
                                                   else Just i)
                                          g.items
                        g' : Game
                        g' = { items := items' } g
                        shown = itemDisplayNameIn g' it
                    in event (ItemPicked it.id)
                         (consume (say ItemMsg (PickUpItem shown) ({ game := g' } st)))
                  Nothing =>
                   if length st.game.player.inventory >= maxPack
                   then say WarningMsg PackFull st
                   else let g = st.game
                            items' : List Item
                            items' = map (\i => if i.id == it.id
                                                   then { location := InPack } i
                                                   else i)
                                         g.items
                            player' : Player
                            player' = { inventory := it.id :: g.player.inventory }
                                        g.player
                            g' : Game
                            g' = markItemFound it.id
                                   ({ items := items', player := player' } g)
                            shown = itemDisplayNameIn g' it
                            message = if it.kind == Amulet
                                         then PickUpAmulet
                                         else PickUpItem shown
                        in event (ItemPicked it.id)
                             (consume (say ItemMsg message ({ game := g' } st)))

||| Rogue's `spread(n)` duration: the nominal value minus 5%, plus a
||| uniform 0..n/10.  For n=850 this gives 808–892 and for n=30 it
||| gives 29–31, matching the public reference ranges.
spread : Int32 -> Rng -> (Int32, Rng)
spread n g =
  let base = n - n `div` 20
      (extra, g') = uniform (cast (n `div` 10)) g
  in (base + cast extra, g')

||| Magic and monster detection only identify themselves when there is
||| something on the level to reveal.  With nothing there, the potion
||| produces a strange feeling and its kind remains unknown.  Magic
||| detection also counts items carried by monsters on this level.
||| Monster detection only counts monsters the player can actually see on
||| the map: an invisible, non-adjacent monster is still concealed and
||| does not make the potion identify itself.
detectionHasTarget : PotionKind -> Game -> Bool
detectionHasTarget PotionMagicDetection g =
  any (\i => case i.location of
               OnFloor d _ => d == g.depth && isMagicalItem i
               _ => False) g.items
  || any (monsterCarriesMagic g) (map (.id) (currentLevel g).monsters)
detectionHasTarget PotionDetectMonsters g =
  any (\m => not (monsterConcealed g m)) (currentLevel g).monsters
detectionHasTarget _ _ = True

||| The original `choose_str("strange", "normal")` after a detection
||| potion finds nothing.
noTargetFeeling : Game -> Msg
noTargetFeeling g =
  if hasStatus Hallucinating g.player then StrangeFeeling else NormalFeeling

applyPotion : PotionKind -> Step -> Step
applyPotion PotionHealing st =
  let p = st.game.player
      (n, rng') = roll p.level 4 st.game.rng
      healed = p.hp + n
      hp' : Int32
      hp' = if healed > p.maxHp then p.maxHp + 1 else healed
      maxHp' : Int32
      maxHp' = if healed > p.maxHp then p.maxHp + 1 else p.maxHp
      p' : Player
      p' = cureSenses ({ hp := hp', maxHp := maxHp' } p)
      g : Game
      g = { rng := rng' } st.game
  in say ItemMsg FeelBetter (setPlayer p' ({ game := g } st))
applyPotion PotionExtraHealing st =
  let p = st.game.player
      (n, rng') = roll p.level 8 st.game.rng
      healed = p.hp + n
      boosted = healed > p.maxHp
      maxHp' : Int32
      maxHp' = if boosted
                  then if healed > p.maxHp + p.level + 1
                          then p.maxHp + 2
                          else p.maxHp + 1
                  else p.maxHp
      hp' : Int32
      hp' = if boosted then maxHp' else healed
      p' : Player
      p' = cureSenses ({ hp := hp', maxHp := maxHp' } p)
      g : Game
      g = { rng := rng' } st.game
  in say ItemMsg FeelMuchBetter (setPlayer p' ({ game := g } st))
applyPotion PotionStrength st =
  let p = st.game.player
  in if p.strength >= 31
        then say ItemMsg AlreadyStrong st
        else let s = p.strength + 1
                 p' : Player
                 p' = { strength := s, maxStrength := max p.maxStrength s } p
             in say ItemMsg FeelStronger (setPlayer p' st)
applyPotion PotionRestoreStrength st =
  let p = st.game.player
      p' : Player
      p' = { strength := p.maxStrength } p
  in say ItemMsg StrengthReturns (setPlayer p' st)
applyPotion PotionPoison st =
  let (drain, rng1) = roll 1 3 st.game.rng
      g : Game
      g = { rng := rng1 } st.game
      wasHallucinating = hasStatus Hallucinating g.player
      clearHead : Player -> Player
      clearHead p =
        { statuses := filter (\s => s.statusKind /= Hallucinating)
                             p.statuses } p
      pCured : Player
      pCured = clearHead g.player
      gCured : Game
      gCured = { player := pCured } g
  in if hasRing RingSustainStrength g
        then let st1 : Step
                 st1 = say ItemMsg SickStrengthHolds ({ game := gCured } st)
             in if wasHallucinating
                   then say ItemMsg (StatusExpires Hallucinating) st1
                   else st1
        else let p = g.player
                 p' : Player
                 p' = clearHead ({ strength := max 0 (p.strength - drain) } p)
             in say WarningMsg
                  (if wasHallucinating then WeakerHeadClears else FeelWeaker)
                  (setPlayer p' ({ game := g } st))
applyPotion PotionConfusion st =
  let (turns, rng') = spread 20 st.game.rng
      p' = addStatus Confused turns st.game.player
      g : Game
      g = { rng := rng' } st.game
  in say ItemMsg FeelConfused (setPlayer p' ({ game := g } st))
applyPotion PotionHallucination st =
  let (turns, rng') = spread 850 st.game.rng
      p' = addStatus Hallucinating turns st.game.player
      g : Game
      g = { rng := rng' } st.game
  in say ItemMsg EverythingStrange
       (setPlayer p' ({ game := g } st))
applyPotion PotionBlindness st =
  let (turns, rng') = spread 850 st.game.rng
      p' = addStatus Blinded turns st.game.player
      g : Game
      g = { rng := rng' } st.game
  in say WarningMsg Blinded (setPlayer p' ({ game := g } st))
applyPotion PotionDetectMonsters st =
  let g0 = st.game
      turns : Int32
      turns = 20
  in if not (detectionHasTarget PotionDetectMonsters g0)
        then say ItemMsg (noTargetFeeling g0) ({ game := g0 } st)
        else let p' = addStatus DetectMonsters turns g0.player
             in say ItemMsg SenseMonsters
                  (setPlayer p' ({ game := g0 } st))
applyPotion PotionMagicDetection st =
  let g0 = st.game
  in if not (detectionHasTarget PotionMagicDetection g0)
        then say ItemMsg (noTargetFeeling g0) st
        else let p' = addStatus DetectMagic 2 g0.player
             in say ItemMsg SenseMagic
                  (setPlayer p' ({ game := g0 } st))
applyPotion PotionHasteSelf st =
  if hasStatus Hasted st.game.player
     then let (extra, rng') = uniform 8 st.game.rng
              p0 = st.game.player
              p1 : Player
              p1 = { statuses :=
                       filter (\s => s.statusKind /= Hasted) p0.statuses } p0
              p' : Player
              p' = if extra == 0
                      then p1
                      else addStatus Fainted (cast extra + 1) p1
              g : Game
              g = { rng := rng', player := p' } st.game
          in say WarningMsg FaintFromExhaustion ({ game := g } st)
     else let (extra, rng') = uniform 4 st.game.rng
              turns : Int32
              turns = cast extra + 4
              p' : Player
              p' = addStatus Hasted turns st.game.player
              g : Game
              g = { rng := rng' } st.game
          in say ItemMsg MovingFaster
               (setPlayer p' ({ game := g } st))
applyPotion PotionSeeInvisible st =
  let (turns, rng') = spread 850 st.game.rng
      p' = cureBlindness (addStatus SeeInvisible turns st.game.player)
      g : Game
      g = { rng := rng' } st.game
  in say ItemMsg EyesStrange (setPlayer p' ({ game := g } st))
applyPotion PotionLevitation st =
  let (turns, rng') = spread 30 st.game.rng
      p' = addStatus Levitated turns st.game.player
      g : Game
      g = { rng := rng' } st.game
  in say ItemMsg Float
       (setPlayer p' ({ game := g } st))
applyPotion PotionRaiseLevel st =
  let p = st.game.player
      amount = max 1 (expForNext p.level - p.exp)
      er = gainExperience p amount st.game.rng
      g : Game
      g = { player := er.player, rng := er.rng } st.game
      st1 = say ItemMsg MoreExperienced ({ game := g } st)
  in addLevelUpMessages er st1

quaff : ItemId -> Step -> Step
quaff iid st =
  case findPackItem st.game iid of
    Nothing => say WarningMsg NoSuchItem st
    Just it =>
      case it.kind of
        Potion k =>
          let shown = itemDisplayNameIn st.game it
              g0 = removePackItem iid st.game
              g1 = if detectionHasTarget k st.game
                      then addKnown (Potion k) g0
                      else g0
              st1 = say ItemMsg (QuaffItem shown)
                            ({ game := g1 } st)
          in consume (applyPotion k st1)
        _ => say WarningMsg CannotQuaff st

eat : ItemId -> Step -> Step
eat iid st =
  case findPackItem st.game iid of
    Nothing => say WarningMsg NoSuchItem st
    Just it =>
      case it.kind of
        Food f =>
          let g0 = removePackItem iid st.game
              (nutrition, rng1) = uniform foodNutritionSpread st.game.rng
              -- `food_left` is signed in the original and a meal adds to
              -- it even below zero, so starving does not reset the deficit
              -- to a fresh stomach.
              hunger0 = g0.player.hunger
              p : Player
              p = { hunger := min stomachSize
                                 (hunger0 + foodNutritionBase
                                          + the Int32 (cast nutrition)) } g0.player
              g1 : Game
              g1 = { player := p, rng := rng1 } g0
              st0 = event (ItemUsed iid) ({ game := g1 } st)
          in if f == SlimeMold
                then consume (say ItemMsg EatSlimeMold st0)
                else let (taste, rng2) = uniform 100 g1.rng
                         awful = taste > 70
                         trippy = hasStatus Hallucinating g1.player
                         message = if awful
                                      then if trippy then EatFoodAwfulTrippy
                                                     else EatFoodAwful
                                      else if trippy then EatFoodTrippy
                                                     else EatFood
                         g2 : Game
                         g2 = { rng := rng2 } g1
                         st1 = say ItemMsg message ({ game := g2 } st0)
                     in if awful
                           then let er = gainExperience g2.player 1 g2.rng
                                    g3 : Game
                                    g3 = { player := er.player
                                         , rng := er.rng } g2
                                in addLevelUpMessages er
                                     (consume ({ game := g3 } st1))
                           else consume st1
        _ => say WarningMsg CannotEat st

equipRingAt : Bool -> Item -> Step -> Step
equipRingAt left it st =
  let p = st.game.player
      p' : Player
      p' = if left
              then { leftRing := Just it.id } p
              else { rightRing := Just it.id } p
      g0 : Game
      g0 = { player := p' } st.game
      g1 : Game
      g1 = addKnown it.kind (recomputeRings g0)
      g : Game
      g = if it.kind == Ring RingAggravateMonster
             then updateCurrentLevel
                    (\l => { monsters := map aggravateMonster l.monsters } l) g1
             else g1
      message = if it.cursed
                   then RingTightens
                   else PutOnRing (itemDisplayNameIn g it)
  in event (ItemUsed it.id)
       (consume (say ItemMsg message ({ game := g } st)))

putOnRing : ItemId -> Step -> Step
putOnRing iid st =
  case findPackItem st.game iid of
    Nothing => say WarningMsg NoSuchItem st
    Just it =>
      case it.kind of
        Ring _ =>
          let p = st.game.player
          in if p.leftRing == Just iid || p.rightRing == Just iid
                then say SystemMsg AlreadyWearingRing st
                else case (p.leftRing, p.rightRing) of
                       (Nothing, _) => equipRingAt True it st
                       (_, Nothing) => equipRingAt False it st
                       _ => say WarningMsg FingersFull st
        _ => say WarningMsg CannotPutOn st

isPotionKind : ItemKind -> Bool
isPotionKind (Potion _) = True
isPotionKind _ = False

isScrollKind : ItemKind -> Bool
isScrollKind (Scroll _) = True
isScrollKind _ = False

isWeaponKind : ItemKind -> Bool
isWeaponKind (Weapon _) = True
isWeaponKind _ = False

isArmorKind : ItemKind -> Bool
isArmorKind (Armor _) = True
isArmorKind _ = False

isRingOrWandKind : ItemKind -> Bool
isRingOrWandKind (Ring _) = True
isRingOrWandKind (Wand _) = True
isRingOrWandKind _ = False

identifyMessage : String -> (Game, Maybe Item) -> Step -> Step
identifyMessage what (g, found) st =
  case found of
    Just it => say ItemMsg
      (IdentifyItem (itemDisplayNameIn g it))
      ({ game := g } st)
    Nothing => say WarningMsg (NoUnidentified what) st

||| Floor food on the current level.  The original food-detection scroll
||| scans `lvl_obj` only; monster packs are not included.
floorFoodCells : Game -> List Coord
floorFoodCells g =
  mapMaybe (\i => case (i.location, i.kind) of
                    (OnFloor d c, Food _) =>
                      if d == g.depth then Just c else Nothing
                    _ => Nothing)
           g.items

||| The original `S_SLEEP` adds `rnd(SLEEPTIME) + 4` to `no_command`,
||| where `SLEEPTIME` is `spread(5)` and evaluates to 5, so the reader
||| loses 4..8 actions.  `no_command` is decremented at the start of each
||| lost turn, so the status must last one turn longer than the number of
||| lost actions.
public export
sleepScrollTurns : Rng -> (Int32, Rng)
sleepScrollTurns g =
  let (extra, g') = uniform 5 g
  in (cast extra + 5, g')

||| The original `S_CONFUSE` sets the `CANHUH` flag, which has no timer
||| and is cleared only by a successful hit.  The stored remaining count
||| is therefore a fixed positive value that `tickStatuses` never
||| decrements.
applyScroll : ScrollKind -> Step -> Step
applyScroll ScrollConfuseMonster st =
  let p : Player
      p = addStatus ConfuseNext 1 st.game.player
  in say ItemMsg HandsGlowRed
       ({ game := { player := p } st.game } st)
applyScroll ScrollMagicMapping st =
  say ItemMsg MapForms
    ({ game := revealMap st.game } st)
applyScroll ScrollHoldMonster st =
  let inRange : Monster -> Bool
      inRange m =
        m.state == Chasing
        && not (monsterHasStatus Held m)
        && chebyshev m.pos st.game.player.pos <= 2
      count = length (filter inRange (currentLevel st.game).monsters)
      g : Game
      g = updateCurrentLevel
            (\l => { monsters := map
                       (\m => if inRange m
                                 then addMonsterStatus Held 1 m
                                 else m)
                       l.monsters } l)
            st.game
      g' : Game
      g' = if count > 0
              then addKnown (Scroll ScrollHoldMonster) g
              else g
  in if count == 0
        then say WarningMsg StrangeSenseOfLoss st
        else say ItemMsg
               (if count == 1 then MonsterFreezes else MonstersFreeze)
               ({ game := g' } st)
applyScroll ScrollSleep st =
  let (turns, rng') = sleepScrollTurns st.game.rng
      p : Player
      p = addStatus Sleeping turns st.game.player
  in say WarningMsg FallAsleep
       ({ game := { player := p, rng := rng' } st.game } st)
applyScroll ScrollEnchantArmor st =
  case st.game.player.worn of
    Nothing => say WarningMsg NotWearingArmor st
    Just iid =>
      case findPackItem st.game iid of
        Nothing => say WarningMsg NotWearingArmor st
        Just it =>
          let g1 : Game
              g1 = updateItem iid
                     (\i => { enchant := i.enchant + 1, cursed := False } i)
                     st.game
              g2 : Game
              g2 = recomputeArmor g1
          in say ItemMsg
               (ArmorGlowsSilver (itemDisplayNameIn g2 it))
               ({ game := g2 } st)
applyScroll ScrollIdentifyPotion st =
  identifyMessage "potions" (identifyFirst isPotionKind st.game) st
applyScroll ScrollIdentifyScroll st =
  identifyMessage "scrolls" (identifyFirst isScrollKind st.game) st
applyScroll ScrollIdentifyWeapon st =
  identifyMessage "weapons" (identifyFirst isWeaponKind st.game) st
applyScroll ScrollIdentifyArmor st =
  identifyMessage "armor" (identifyFirst isArmorKind st.game) st
applyScroll ScrollIdentifyRingOrWand st =
  identifyMessage "rings or wands"
    (identifyFirst isRingOrWandKind st.game) st
applyScroll ScrollScareMonster st =
  say ItemMsg ManiacalLaughter st
applyScroll ScrollFoodDetection st =
  let g0 = st.game
      cells = floorFoodCells g0
  in if null cells
        then say ItemMsg NoseTingles st
        else let p' = addStatus DetectFood 2 g0.player
                 g : Game
                 g = addKnown (Scroll ScrollFoodDetection)
                       ({ player := p' } g0)
             in say ItemMsg SenseFood ({ game := g } st)
applyScroll ScrollTeleportation st = teleportPlayer st
applyScroll ScrollEnchantWeapon st =
  case st.game.player.wielded of
    Nothing => say WarningMsg NotWieldingWeapon st
    Just iid =>
      case findPackItem st.game iid of
        Nothing => say WarningMsg NotWieldingWeapon st
        Just it =>
          let (choice, rng') = uniform 2 st.game.rng
              updated : Item
              updated = if choice == 0
                           then { hitBonus := it.hitBonus + 1, cursed := False } it
                           else { enchant := it.enchant + 1, cursed := False } it
              g1 : Game
              g1 = updateItem iid (const updated)
                     ({ rng := rng' } st.game)
              g2 : Game
              g2 = recomputeWeapon g1
          in say ItemMsg
               (WeaponGlowsBlue (itemDisplayNameIn g2 updated))
               ({ game := g2 } st)
applyScroll ScrollCreateMonster st = createMonsterNear st
applyScroll ScrollRemoveCurse st =
  let p = st.game.player
      equipped : List ItemId
      equipped = catMaybes [p.wielded, p.worn, p.leftRing, p.rightRing]
      g1 : Game
      g1 = foldl (\g, iid => updateItem iid
                                  (\i => { cursed := False } i) g)
                 st.game equipped
      g2 : Game
      g2 = recomputeRings (recomputeArmor (recomputeWeapon g1))
  in say ItemMsg SurgeOfRelief ({ game := g2 } st)
applyScroll ScrollAggravateMonsters st =
  let g : Game
      g = updateCurrentLevel
            (\l => { monsters := map aggravateMonster l.monsters } l) st.game
  in say WarningMsg GrowlEverywhere
       ({ game := g } st)
applyScroll ScrollProtectArmor st =
  case st.game.player.worn of
    Nothing => say WarningMsg NotWearingArmor st
    Just iid =>
      case findPackItem st.game iid of
        Nothing => say WarningMsg NotWearingArmor st
        Just it =>
          let g : Game
              g = updateItem iid (\i => { protected := True } i) st.game
          in say ItemMsg
               (ArmorFeelsProtected (itemDisplayNameIn g it))
               ({ game := g } st)

read : ItemId -> Step -> Step
read iid st =
  case findPackItem st.game iid of
    Nothing => say WarningMsg NoSuchItem st
    Just it =>
      case it.kind of
        Scroll k =>
          let shown = itemDisplayNameIn st.game it
              g0 = removePackItem iid st.game
              g1 = if k == ScrollFoodDetection || k == ScrollHoldMonster
                      then g0
                      else addKnown (Scroll k) g0
              st1 = say ItemMsg (ReadScroll shown)
                            ({ game := g1 } st)
          in consume (applyScroll k st1)
        _ => say WarningMsg CannotRead st

||| Send the monster after the player, like the original `runto()`.
runto : MonsterId -> Game -> Game
runto i g = updateCurrentLevel (updateMonster i runtoMonster) g

||| A damage bolt that has reflected all the way back to the player deals
||| the same dice it would deal to a monster.  The player gets no separate
||| magic saving throw, so the roll is applied directly.
boltSelfDamage : Int32 -> Int32 -> Step -> Step
boltSelfDamage n sides st =
  let (dmg, rng') = roll n sides st.game.rng
      g : Game
      g = { rng := rng' } st.game
  in damagePlayer (OtherDeath "killed by a bolt") dmg ({ game := g } st)

||| A beam wand gives its target a magic saving throw before any damage is
||| rolled.  On a successful save a bolt (lightning, fire, cold) passes
||| through and can hit a monster further along the line; a magic missile
||| simply vanishes.  Lightning, fire and cold leave a saved monster
||| running.  On a failed save a dragon reflects a flame without taking
||| damage, and the beam stops.  A beam that reflects back to the player
||| deals its dice to the player after any saved monsters.
beamDamage : (MonsterKind -> Msg) -> Bool -> Bool -> Bool -> Int32 -> Int32
           -> AttackLead -> Dir -> Step -> Step
beamDamage savedMsg wakes reflects pierces n sides lead dir st =
  let hitsPlayer = elem st.game.player.pos (beamCells st.game dir)
  in case beamTargets st.game dir of
       [] => if hitsPlayer
                then boltSelfDamage n sides st
                else say WarningMsg BeamFizzles st
       targets => go hitsPlayer targets st
  where
    go : Bool -> List (Coord, Monster) -> Step -> Step
    go hits [] st' = if hits then boltSelfDamage n sides st' else st'
    go hits ((_, m) :: rest) st' =
      let (saved, rng1) = monsterMagicSave m st'.game.rng
          g1 : Game
          g1 = { rng := rng1 } st'.game
      in if saved
            then let g2 : Game
                     g2 = if wakes then runto m.id g1 else g1
                     st1 : Step
                     st1 = say ItemMsg (savedMsg m.kind) ({ game := g2 } st')
                 in if pierces then go hits rest st1 else st1
            else if reflects && m.kind == Dragon
                    then say ItemMsg FlameBouncesOffDragon
                           ({ game := g1 } st')
                    else let (dmg, rng2) = roll n sides rng1
                             g : Game
                             g = { rng := rng2 } g1
                         in damageMonster (runtoMonster m) dmg lead
                              ({ game := g } st')

||| The original `drain()` reaches every monster in the hero's room.
||| When the hero is in a passage it reaches the monsters in the same
||| numbered passageway, which is a connected corridor/door component.
||| A player standing on a door is treated as being in the passage; the
||| original also keeps the room they came from in `proom`, so that room
||| is drained too.
drainTargets : Game -> List Monster
drainTargets g =
  let lvl = currentLevel g
  in case roomAt lvl g.player.pos of
       Just r => filter (\m => roomContains r m.pos) lvl.monsters
       Nothing =>
         let passage = passageCells lvl g.player.pos
             inPassage =
               filter (\m => elem m.pos passage) lvl.monsters
             inOldRoom =
               if isDoorAt lvl g.player.pos
                  then case g.previousRoom of
                         Nothing => []
                         Just r => filter (\m => roomContains r m.pos)
                                           lvl.monsters
                  else []
         in inOldRoom ++ inPassage

applyWand : WandKind -> Dir -> Step -> Step
applyWand WandLight dir st =
  say ItemMsg WandFloodsLight
    ({ game := revealRoom st.game } st)
applyWand WandInvisibility dir st =
  let p : Player
      p = addStatus Invisible 20 st.game.player
  in say ItemMsg FadeOutOfSight ({ game := { player := p } st.game } st)
applyWand WandLightning dir st =
  beamDamage BoltWhizzesPast True False True 6 6 WandLightning dir st
applyWand WandFire dir st =
  beamDamage FlameWhizzesPast True True True 6 6 WandFire dir st
applyWand WandCold dir st =
  beamDamage IceWhizzesPast True False True 6 6 WandCold dir st
applyWand WandMagicMissile dir st =
  beamDamage (const MagicMissileVanishes) False False False 1 4
             WandMagicMissile dir st
applyWand WandPolymorph dir st =
  case beamTarget st.game dir of
    Nothing => say WarningMsg BeamFizzles st
    Just (_, m) =>
      let (kindOpt, rng1) = pick monsterOrder st.game.rng
      in case kindOpt of
           Nothing => say WarningMsg BeamFizzles st
           Just kind =>
             let (m', rng2) = polymorphMonster m kind rng1
                 lvl = currentLevel st.game
                 lvl' : Level
                 lvl' = updateMonster m.id (const m') lvl
                 g0 : Game
                 g0 = { rng := rng2 }
                        (updateCurrentLevel (const lvl') st.game)
                 g : Game
                 g = releaseFlytrapBeam m g0
                 -- `new_monster` starts the new form non-running unless the
                 -- player wears the aggravate ring, which calls `runto()`.
                 gAggr : Game
                 gAggr = if hasRing RingAggravateMonster g
                            then updateCurrentLevel
                                   (updateMonster m.id
                                     (\mm => { state := Chasing } mm)) g
                            else g
                 -- The original identifies the wand only when the player
                 -- can see the monster that changed.
                 g' : Game
                 g' = if monsterVisible gAggr m'
                         then addKnown (Wand WandPolymorph) gAggr
                         else gAggr
                 -- The original `WS_POLYMORPH` changes the monster without
                 -- announcing the new form, so only the zap itself is logged.
             in { game := g' } st
applyWand WandHasteMonster dir st =
  case beamTarget st.game dir of
    Nothing => say WarningMsg BeamFizzles st
    Just (_, m) =>
      let lvl = currentLevel st.game
          lvl' : Level
          lvl' = updateMonster m.id (addMonsterStatus Hasted 20) lvl
          g : Game
          g = updateCurrentLevel (const lvl') st.game
      in say ItemMsg (MonsterSpeedsUp m.kind)
           ({ game := g } st)
applyWand WandSlowMonster dir st =
  case beamTarget st.game dir of
    Nothing => say WarningMsg BeamFizzles st
    Just (_, m) =>
      let lvl = currentLevel st.game
          lvl' : Level
          lvl' = updateMonster m.id (addMonsterStatus Slowed 20) lvl
          g : Game
          g = updateCurrentLevel (const lvl') st.game
      in say ItemMsg (MonsterSlowsDown m.kind)
           ({ game := g } st)
applyWand WandDrainLife _ st =
  let g = st.game
      p = g.player
      monsters = drainTargets g
      count = length monsters
  in if count == 0
       then say ItemMsg DrainLifeTingling st
       else let hp' = p.hp `div` 2
                each = hp' `div` cast count
                p' : Player
                p' = { hp := hp' } p
                g' : Game
                g' = { player := p' } g
                st0 : Step
                st0 = { game := g' } st
            in if each <= 0
                  then st0
                  else foldl (\s, m => damageMonster (runtoMonster m) each
                                                     DrainLife s)
                             st0 monsters
applyWand WandNothing dir st =
  say ItemMsg NothingHappens st
applyWand WandTeleportAway dir st =
  case beamTarget st.game dir of
    Nothing => say WarningMsg BeamFizzles st
    Just (_, m) => teleportMonster m
                     ({ game := releaseFlytrapBeam m st.game } st)
applyWand WandTeleportTo dir st =
  teleportPlayer st
applyWand WandCancellation dir st =
  case beamTarget st.game dir of
    Nothing => say WarningMsg BeamFizzles st
    Just (_, m) =>
      let lvl = currentLevel st.game
          statuses' : List Status
          statuses' = MkStatus Cancelled 1
                      :: filter (\s => s.statusKind /= Mimicking
                                       && s.statusKind /= Cancelled)
                                m.statuses
          lvl' : Level
          lvl' = updateMonster m.id
                   (\mm => { statuses := statuses' } mm) lvl
          g : Game
          g = releaseFlytrapBeam m
                (updateCurrentLevel (const lvl') st.game)
      in say ItemMsg (MonsterOrdinary m.kind)
           ({ game := g } st)

zap : ItemId -> Dir -> Step -> Step
zap iid dir st =
  case findPackItem st.game iid of
    Nothing => say WarningMsg NoSuchItem st
    Just it =>
      case it.kind of
        Wand k =>
          if it.charges <= 0 then
            say WarningMsg WandSputters st
          else if k == WandDrainLife && st.game.player.hp < 2 then
            consume (say WarningMsg TooWeakToDrain st)
          else
            let shown = itemDisplayNameIn st.game it
                g0 : Game
                g0 = case k of
                       WandPolymorph => st.game
                       _ => addKnown (Wand k) st.game
                g1 : Game
                g1 = updateItem iid (\i => { charges := i.charges - 1 } i) g0
                st1 = say ItemMsg (ZapWand shown)
                            ({ game := g1 } st)
            in consume (applyWand k dir st1)
        _ => say WarningMsg CannotZap st

throwPath : Game -> Dir -> List Coord
throwPath g d = go 1
  where
    delta' : Coord
    delta' = delta d

    at : Int32 -> Coord
    at n = MkCoord (g.player.pos.x + delta'.x * n)
                   (g.player.pos.y + delta'.y * n)

    go : Int32 -> List Coord
    go n =
      if n > 6
         then []
         else let c = at n
              in case tileAt (currentLevel g).tiles c of
                   Nothing => []
                   Just t => if walkable t then c :: go (n + 1) else []

throwLanding : Game -> List Coord -> (Coord, Maybe Monster)
throwLanding g = go g.player.pos
  where
    go : Coord -> List Coord -> (Coord, Maybe Monster)
    go prev [] = (prev, Nothing)
    go prev (c :: cs) =
      case monsterAt (currentLevel g) c of
        Just m => (prev, Just m)
        Nothing => go c cs

||| The wielded weapon that launches `it`, if any: a short bow for an
||| arrow.  The original compares `cur_weapon->o_which` with `o_launch`.
launcherFor : Game -> Item -> Maybe Item
launcherFor g it =
  case it.kind of
    Weapon w =>
      case weaponLauncher w of
        Nothing => Nothing
        Just lw =>
          case g.player.wielded of
            Nothing => Nothing
            Just wid =>
              case findPackItem g wid of
                Just bow => if bow.kind == Weapon lw then Just bow else Nothing
                Nothing => Nothing
    _ => Nothing

||| The original `roll_em` for a thrown weapon.  An arrow shot from a
||| wielded short bow uses its thrown damage plus the bow's bonuses; an
||| arrow thrown by hand uses its 1d1 melee damage.  Every other weapon
||| uses its thrown damage.  Rings only help the wielded weapon, so they
||| do not count here.  Strength adds to damage as in melee.
thrownProfile : Game -> Item -> (Int32, Int32, Int32, Int32)
thrownProfile g it =
  case it.kind of
    Weapon w =>
      case launcherFor g it of
        Just bow =>
          let (d, s) = weaponThrowDamage w
          in (d, s, it.hitBonus + bow.hitBonus, it.enchant + bow.enchant)
        Nothing =>
          let (d, s) = case weaponLauncher w of
                         Just _ => weaponDamage w
                         Nothing => weaponThrowDamage w
          in (d, s, it.hitBonus, it.enchant)
    _ => (1, 2, 0, 0)

||| Does a thrown item hit?  Weapons use the player's to-hit percentage
||| with the missile's (and launcher's) hit bonus in place of the wielded
||| weapon's.  Potions always reach the target they fly into.
thrownHits : Game -> Item -> Monster -> Rng -> (Bool, Rng)
thrownHits g it m r =
  case it.kind of
    Weapon _ =>
      let (_, _, hit, _) = thrownProfile g it
          p = g.player
          chance = max 0 (min 100 (5 + 5 * p.level
                                     + 5 * (monsterSpec m.kind).ac + hit))
          (n, r') = roll 1 100 r
      in (n <= chance, r')
    _ => (True, r)

throwDamage : Game -> Item -> Rng -> (Int32, Rng)
throwDamage g it r =
  case it.kind of
    Weapon _ =>
      let (dice, sides, _, dmg) = thrownProfile g it
          (n, r') = roll dice sides r
      in (max 1 (n + dmg + strengthDamageBonus (effectiveStrength g.player)), r')
    _ =>
      let (n, r') = roll 1 2 r
      in (max 1 n, r')

||| Take one item off a stack.  A single item leaves the pack whole; a
||| stack of missiles gives up one new item with the next id, like the
||| original `leave_pack` with `all = FALSE`.
takeOneFromPack : Item -> Game -> (Item, Game)
takeOneFromPack it g =
  if it.count > 1 && isStackable it
     then let one : Item
              one = { id := g.nextItemId, count := 1 } it
              items' : List Item
              items' = map (\i => if i.id == it.id
                                    then the Item ({ count := it.count - 1 } i)
                                    else i) g.items
          in (one, { items := items' ++ [one]
                   , nextItemId := g.nextItemId + 1 } g)
     else (it, { player := { inventory := filter (/= it.id)
                                         g.player.inventory } g.player } g)

throwItem : ItemId -> Dir -> Step -> Step
throwItem iid dir st =
  case findPackItem st.game iid of
    Nothing => say WarningMsg NoSuchItem st
    Just it0 =>
      let p = st.game.player
          equipped = p.wielded == Just iid || p.worn == Just iid
                     || p.leftRing == Just iid || p.rightRing == Just iid
      in if equipped
            then say WarningMsg TakeOffBeforeThrowing st
            else let (landing, targetM) =
                       throwLanding st.game (throwPath st.game dir)
                     (it, gOne) = takeOneFromPack it0 st.game
                     isPotion = case it.kind of
                                  Potion _ => True
                                  _ => False
                     isWeapon = case it.kind of
                                  Weapon _ => True
                                  _ => False
                     shown = itemDisplayNameIn st.game it
                     -- The hit roll comes first, like `hit_monster`.
                     (hits, rngHit) = the (Bool, Rng) $ case targetM of
                                        Nothing => (False, gOne.rng)
                                        Just m => thrownHits gOne it m gOne.rng
                     -- A potion only breaks on a target.  A weapon that hits
                     -- is spent; one that misses or flies free lands.
                     gone = isJust targetM && (isPotion || (isWeapon && hits))
                     items' : List Item
                     items' = if gone
                                 then filter (\i => i.id /= it.id) gOne.items
                                 else map (\i => if i.id == it.id
                                                   then { location :=
                                                            OnFloor st.game.depth
                                                                    landing } i
                                                   else i)
                                          gOne.items
                     g0 : Game
                     g0 = { items := items', rng := rngHit } gOne
                     message = ThrowItem shown (isPotion && isJust targetM)
                     base = event (ItemDropped it.id)
                              (say ItemMsg message ({ game := g0 } st))
                 in case targetM of
                      Nothing => consume base
                      Just m =>
                        if not hits
                           then -- A missed weapon still goes through
                                -- `fight()`, which runs the target first.
                                let gMiss : Game
                                    gMiss = if isWeapon
                                               then revealMimic m.id
                                                      (updateCurrentLevel
                                                        (updateMonster m.id
                                                          (const (runtoMonster m)))
                                                        base.game)
                                               else base.game
                                in consume (say CombatMsg
                                             (ThrownMisses (itemName it.kind) m.kind)
                                             ({ game := gMiss } base))
                           else
                        let gB = base.game
                            (dmg, rng') = throwDamage gB it gB.rng
                            armed = isWeapon
                                    && hasStatus ConfuseNext gB.player
                            (m', player') = the (Monster, Player)
                                              (if armed
                                                  then applyConfuseNext
                                                         m gB.player
                                                  else (m, gB.player))
                            g1 : Game
                            g1 = { rng := rng', player := player' } gB
                            -- `fight()` also serves thrown weapons, so a
                            -- weapon hit runs the target; a potion does not
                            -- go through `fight()`.
                            mEff : Monster
                            mEff = if isWeapon then runtoMonster m' else m'
                            stHit = damageMonster mEff dmg
                                      ThrownItem ({ game := g1 } base)
                        in consume (if armed
                                       then say ItemMsg
                                              (StatusExpires ConfuseNext) stHit
                                       else stHit)

equipWeapon : Item -> Step -> Step
equipWeapon it st =
  let g0 : Game
      g0 = { player := { wielded := Just it.id } st.game.player } st.game
      g : Game
      g = addKnown it.kind (recomputeWeapon g0)
      message = if it.cursed
                   then WeaponWeldsToHand (itemName it.kind)
                   else WieldItem (itemDisplayNameIn g it)
  in event (ItemUsed it.id)
       (consume (say ItemMsg message ({ game := g } st)))

wield : ItemId -> Step -> Step
wield iid st =
  case findPackItem st.game iid of
    Nothing => say WarningMsg NoSuchItem st
    Just it =>
      case it.kind of
        Weapon _ =>
          if st.game.player.wielded == Just iid
             then say SystemMsg AlreadyWielding st
             else case st.game.player.wielded of
                    Just old =>
                      case findPackItem st.game old of
                        Just oldItem =>
                          if oldItem.cursed
                             then say WarningMsg WeaponWelded st
                             else equipWeapon it st
                        Nothing => equipWeapon it st
                    Nothing => equipWeapon it st
        _ => say WarningMsg CannotWield st

equipArmor : Item -> Step -> Step
equipArmor it st =
  let g0 : Game
      g0 = { player := { worn := Just it.id } st.game.player } st.game
      g : Game
      g = addKnown it.kind (recomputeArmor g0)
      message = if it.cursed
                   then ArmorTightens (itemName it.kind)
                   else WearArmor (itemDisplayNameIn g it)
  in event (ItemUsed it.id)
       (consume (say ItemMsg message ({ game := g } st)))

wear : ItemId -> Step -> Step
wear iid st =
  case findPackItem st.game iid of
    Nothing => say WarningMsg NoSuchItem st
    Just it =>
      case it.kind of
        Armor _ =>
          if st.game.player.worn == Just iid
             then say SystemMsg AlreadyWearingArmor st
             else case st.game.player.worn of
                    Just old =>
                      case findPackItem st.game old of
                        Just oldItem =>
                          if oldItem.cursed
                             then say WarningMsg CannotRemoveCursedArmor st
                             else equipArmor it st
                        Nothing => equipArmor it st
                    Nothing => equipArmor it st
        _ => say WarningMsg CannotWear st

takeOff : ItemId -> Step -> Step
takeOff iid st =
  let g = st.game
      p = g.player
      isRing = p.leftRing == Just iid || p.rightRing == Just iid
  in if p.worn == Just iid
        then case findPackItem g iid of
               Nothing => say WarningMsg NotWearingThat st
               Just it =>
                 if it.cursed
                    then say WarningMsg CannotRemoveCursedArmor st
                    else let p' : Player
                             p' = { worn := Nothing } p
                             g1 : Game
                             g1 = recomputeArmor ({ player := p' } g)
                         in event (ItemUsed iid)
                              (consume (say ItemMsg
                                (TakeOffItem (itemDisplayNameIn g1 it))
                                ({ game := g1 } st)))
        else if isRing
                then case findPackItem g iid of
                       Nothing => say WarningMsg NotWearingThat st
                       Just it =>
                         if it.cursed
                            then say WarningMsg CannotRemoveCursedRing st
                            else let p' : Player
                                     p' = { leftRing :=
                                              if p.leftRing == Just iid
                                                 then Nothing else p.leftRing
                                          , rightRing :=
                                              if p.rightRing == Just iid
                                                 then Nothing else p.rightRing
                                          } p
                                     g1 : Game
                                     g1 = recomputeRings ({ player := p' } g)
                                 in event (ItemUsed iid)
                                      (consume (say ItemMsg
                                        (TakeOffItem (itemDisplayNameIn g1 it))
                                        ({ game := g1 } st)))
                else say WarningMsg NotWearingThat st

dropItem : ItemId -> Step -> Step
dropItem iid st =
  case findPackItem st.game iid of
    Nothing => say WarningMsg NoSuchItem st
    Just it =>
      let p0 = st.game.player
          equipped = p0.wielded == Just iid || p0.worn == Just iid
                     || p0.leftRing == Just iid || p0.rightRing == Just iid
      in if equipped && it.cursed
            then say WarningMsg CannotLetGoCursed st
            else let p1 : Player
                     p1 = if p0.wielded == Just iid
                             then { wielded := Nothing } p0
                             else if p0.worn == Just iid
                                     then { worn := Nothing } p0
                                     else if p0.leftRing == Just iid
                                             then { leftRing := Nothing } p0
                                             else if p0.rightRing == Just iid
                                                     then { rightRing := Nothing }
                                                          p0
                                                     else p0
                     g1 : Game
                     g1 = recomputeRings (recomputeArmor
                            (recomputeWeapon ({ player := p1 } st.game)))
                     p2 : Player
                     p2 = { inventory := filter (/= iid) g1.player.inventory }
                            g1.player
                     items' : List Item
                     items' = map (\i => if i.id == iid
                                            then { location := OnFloor st.game.depth
                                                              st.game.player.pos } i
                                            else i)
                                  g1.items
                     g : Game
                     g = { player := p2, items := items' } g1
                 in event (ItemDropped iid)
                      (consume (say ItemMsg
                        (DropItem (itemDisplayNameIn g it))
                        ({ game := g } st)))

playerAction : Command -> Step -> Step
playerAction (Move d) st = playerMove d st
playerAction Wait st = consume st
playerAction Search st = searchArea st
playerAction PickUp st = pickUp st
playerAction (Quaff i) st = quaff i st
playerAction (Read i) st = read i st
playerAction (Eat i) st = eat i st
playerAction (Wield i) st = wield i st
playerAction (Wear i) st = wear i st
playerAction (PutOnRing i) st = putOnRing i st
playerAction (TakeOff i) st = takeOff i st
playerAction (Drop i) st = dropItem i st
playerAction (Throw i d) st = throwItem i d st
playerAction (Zap i d) st = zap i d st
playerAction Descend st = stairsAction Down st
playerAction Ascend st = stairsAction Up st

free : Game -> Coord -> Coord -> Bool
free g from target =
  let lvl = currentLevel g
  in target /= from
     && inBounds target
     && (case tileAt lvl.tiles target of
           Just t => monsterPassable t
           Nothing => False)
     && target /= g.player.pos
     && isNothing (monsterAt lvl target)
     && not (scareScrollAt g target)

||| The original `diag_ok`: a diagonal step is legal only when both
||| orthogonal cells are passable terrain.
diagOk : Grid -> Coord -> Coord -> Bool
diagOk tiles (MkCoord fx fy) (MkCoord tx ty) =
  fx == tx || fy == ty
  || (maybe False monsterPassable (tileAt tiles (MkCoord tx fy))
      && maybe False monsterPassable (tileAt tiles (MkCoord fx ty)))

||| A melee attack uses the same reachability rule as a chase step: the
||| target must be adjacent and, when it is diagonal, both orthogonal
||| cells must pass `diag_ok`.  The original `chase()` tests the hero's
||| cell with `diag_ok`, so a monster cannot strike through a wall corner
||| even though it could see the player over it.
public export
canStrike : Game -> Coord -> Coord -> Bool
canStrike g from to =
  adjacent from to && diagOk (currentLevel g).tiles from to

||| One greedy step toward `to`.  This follows the original `chase()`
||| scan: columns run outside rows, diagonal moves require `diagOk`, and
||| equal-distance candidates are chosen with the reservoir roll
||| `rnd(++plcnt)`.  The scan can consume RNG even when no cell improves
||| the distance, so the caller threads the returned generator.
stepToward : Game -> Coord -> Coord -> (Maybe Coord, Rng)
stepToward g from to =
  let lvl = currentLevel g
      cells = [ MkCoord x y
              | x <- [from.x - 1, from.x, from.x + 1]
              , y <- [from.y - 1, from.y, from.y + 1] ]
      go : Int32 -> Int32 -> Coord -> Rng -> List Coord -> (Coord, Rng)
      go cur plcnt best rng [] = (best, rng)
      go cur plcnt best rng (c :: cs) =
        if not (free g from c) || not (diagOk lvl.tiles from c)
           then go cur plcnt best rng cs
           else let d = distanceSquared c to
                in if d < cur
                      then go d 1 c rng cs
                      else if d == cur
                              then let (r, rng') =
                                         uniform (cast (plcnt + 1)) rng
                                       plcnt' = plcnt + 1
                                   in if r == 0
                                         then go cur plcnt' c rng' cs
                                         else go cur plcnt' best rng' cs
                              else go cur plcnt best rng cs
      result = go (distanceSquared from to) 1 from g.rng cells
  in if fst result == from
        then (Nothing, snd result)
        else (Just (fst result), snd result)

||| The doors on a room's one-cell boundary.  The original `room` keeps
||| `r_exit` in the order doors were dug along the connectivity graph;
||| `doorOrder` supplies that order for generated levels.  Doors that are
||| not on the connectivity graph (hand-built test levels) fall back to the
||| row-major boundary scan so the tie order stays deterministic and no
||| exit is lost.
public export
roomExits : Level -> Room -> List Coord
roomExits lvl r =
  let boundary =
        filter (isDoorAt lvl)
          [ MkCoord x y
          | y <- range (r.y - 1) (r.y + r.h)
          , x <- range (r.x - 1) (r.x + r.w)
          , x == r.x - 1 || x == r.x + r.w
            || y == r.y - 1 || y == r.y + r.h
          ]
      ordered = filter (\c => elem c boundary) (nub (doorOrder lvl.rooms))
      extra = filter (\c => not (elem c ordered)) boundary
  in ordered ++ extra

||| The doors that terminate the passage network containing `from`.
passageExits : Level -> Coord -> List Coord
passageExits lvl from = filter (isDoorAt lvl) (passageCells lvl from)

||| The nearest coordinate in the list, keeping the earlier one on a tie.
nearestTo : Coord -> List Coord -> Maybe Coord
nearestTo to cs = go Nothing cs
  where
    go : Maybe Coord -> List Coord -> Maybe Coord
    go best [] = best
    go Nothing (c :: rest) = go (Just c) rest
    go (Just b) (c :: rest) =
      if distanceSquared c to < distanceSquared b to
         then go (Just c) rest
         else go (Just b) rest

||| Rogue 5.4.4 sends a chaser to the exit of its own room when the
||| target is in another room, picking the exit with the smallest squared
||| distance to the target.  The original compares with strict `<`, so the
||| earliest exit wins ties; `roomExits` keeps the door-construction order.
||| A chaser standing on a door follows the passage network to the exit
||| nearest its target.  If that exit is the door it is standing on, it
||| closes in directly.  `targetRoom` supplies the original `proom`: when
||| the player stands on a door the original still treats them as being in
||| the room they left, so a chaser in another room heads for its own exit
||| instead of the door itself.
chaseGoalWith : Maybe Room -> Level -> Coord -> Coord -> Coord
chaseGoalWith targetRoom lvl from to =
  let nearestExit : List Coord -> Coord
      nearestExit exits =
        case nearestTo to exits of
          Nothing => to
          Just e => e
      toRoom : Maybe Room
      toRoom =
        case roomAt lvl to of
          Just r => Just r
          Nothing => targetRoom
  in case (roomAt lvl from, toRoom) of
    (Just rer, Just ree) =>
      if rer == ree
         then to
         else nearestExit (roomExits lvl rer)
    (Nothing, Just _) =>
      if isDoorAt lvl from
         then case nearestTo to (passageExits lvl from) of
                Nothing => to
                Just e => if e == from then to else e
         else to
    _ => to

chaseGoal : Level -> Coord -> Coord -> Coord
chaseGoal = chaseGoalWith Nothing

||| The room a chasing monster should treat the player as occupying.
||| Only a player standing on a door falls back to the previous room.
playerChaseRoom : Game -> Maybe Room
playerChaseRoom g =
  if isDoorAt (currentLevel g) g.player.pos
     then g.previousRoom
     else Nothing

stealGold : Monster -> Step -> Step
stealGold m st =
  let g = st.game
      (amount, rng') = roll 1 10 g.rng
      stolen = min amount g.player.gold
      p' : Player
      p' = { gold := g.player.gold - stolen } g.player
      g1 : Game
      g1 = { rng := rng', player := p' } g
  in if stolen <= 0
        then say CombatMsg
               (MonsterFindsNoGold m.kind)
               ({ game := g1 } st)
        else say WarningMsg
               (MonsterSnatchesGold m.kind stolen)
               (teleportMonster m ({ game := g1 } st))

stealItem : Monster -> Step -> Step
stealItem m st =
  let g = st.game
      p = g.player
      equipped : Item -> Bool
      equipped i =
        p.wielded == Just i.id || p.worn == Just i.id
        || p.leftRing == Just i.id || p.rightRing == Just i.id
      candidates = filter (not . equipped) (packItems g)
      picked = pick candidates g.rng
      choice = fst picked
      rng' = snd picked
  in case choice of
       Nothing => say CombatMsg
                    (MonsterFindsNothing m.kind)
                    st
       Just it =>
         let p' : Player
             p' = { inventory := filter (/= it.id) p.inventory } p
             items' : List Item
             items' = map (\i => if i.id == it.id
                                    then { location := CarriedBy m.id } i
                                    else i) g.items
             g1 : Game
             g1 = { rng := rng', player := p', items := items' } g
         in say WarningMsg
              (MonsterSnatchesItem m.kind (itemDisplayNameIn g it))
              (teleportMonster m ({ game := g1 } st))

||| Apply the on-hit special ability of a monster.  Only one offensive
||| status/steal ability is expected per kind, but the order is fixed so
||| future kinds with several abilities stay deterministic.
monsterAbilityOnHit : Monster -> Step -> Step
monsterAbilityOnHit m st =
  if isJust st.game.over then st
  else if isCancelled m then st
  else if hasAbility Freeze m.kind
             then say WarningMsg
                    (MonsterFreezesYou m.kind)
                    (setPlayer (addStatus Held 3 st.game.player) st)
     else if hasAbility HoldingAttack m.kind
             then say WarningMsg
                    (MonsterHoldsYou m.kind)
                    ({ game := { flytrapHold := True } st.game } st)
     else if hasAbility DrainLife m.kind
             then let (amount, rng') = roll 1 5 st.game.rng
                      p = st.game.player
                      maxHp' = max 1 (p.maxHp - amount)
                      p' : Player
                      p' = { maxHp := maxHp', hp := min p.hp maxHp' } p
                      g : Game
                      g = { rng := rng', player := p' } st.game
                      st' = say WarningMsg
                              (MonsterDrainsMaxHp m.kind amount)
                              ({ game := g } st)
                  in if p'.hp < p.hp then markHurt st' else st'
     else if hasAbility DrainStrength m.kind
             then if hasRing RingSustainStrength st.game
                     then say WarningMsg
                            (MonsterTriesWeaken m.kind)
                            st
                     else let p = st.game.player
                              p' : Player
                              p' = { strength := max 0 (p.strength - 1) } p
                          in say WarningMsg
                               (MonsterWeakensYou m.kind)
                               (setPlayer p' st)
     else if hasAbility DrainExperience m.kind
             then let p = st.game.player
                      newLevel = max 1 (p.level - 1)
                      newMax = max 1 (p.maxHp - 1)
                      p' : Player
                      p' = { level := newLevel
                           , exp := min p.exp (expForLevel newLevel)
                           , maxHp := newMax
                           , hp := min p.hp newMax
                           } p
                      st' = say WarningMsg
                              (MonsterDrainsLifeForce m.kind)
                              (setPlayer p' st)
                  in if p'.hp < p.hp then markHurt st' else st'
     else if hasAbility RustArmor m.kind
             then rustPlayerArmor (RustMonster m.kind) st
     else if hasAbility StealGold m.kind
             then stealGold m st
     else if hasAbility StealItem m.kind
             then stealItem m st
     else st

||| Apply ranged damage from a monster.  Used by arrows and by the
||| dragon's fire breath.
applyRangedHit : AttackLead -> Monster -> Int32 -> Game -> Step -> Step
applyRangedHit lead m dmg g1 st =
  let hp' = g1.player.hp - dmg
  in if hp' <= 0
       then let player' : Player
                player' = { hp := 0 } g1.player
                g2 : Game
                g2 = { player := player'
                     , over := Just (Dead (KilledBy m.kind))
                     } g1
            in markHurt (event PlayerDied
                 (say WarningMsg
                   (Die True (KilledBy m.kind))
                   ({ game := g2 } st)))
       else let player' : Player
                player' = { hp := hp' } g1.player
                g2 : Game
                g2 = { player := player' } g1
                st' = event (MonsterAttacked m.id dmg)
                        (say CombatMsg
                          (RangedHit lead dmg)
                          ({ game := g2 } st))
            in if dmg > 0 then markHurt st' else st'

rangedStrike : Monster -> Step -> Step
rangedStrike m st =
  let g = st.game
  in if hasAbility FireBreath m.kind
       then let (dmg, rng') = roll 6 6 g.rng
                g1 : Game
                g1 = { rng := rng' } g
            in applyRangedHit
                 (BreathFire m.kind)
                 m dmg g1 st
       else let (result, rng') = monsterAttack g.player m g.rng
                g1 : Game
                g1 = { rng := rng' } g
                lead = ArrowFire m.kind
            in case result of
                 Miss =>
                   say CombatMsg (RangedMiss lead)
                       ({ game := g1 } st)
                 Hit dmg => applyRangedHit lead m dmg g1 st
                 Killed dmg => applyRangedHit lead m dmg g1 st

||| A venus flytrap's damage follows the original `vf_hit` string rewrite:
||| the first hit deals 1, each later hit deals one more than the current
||| counter, and even a miss deals the current counter.  The counter is
||| shared by every flytrap and only a flytrap's death resets it.
flytrapStrike : Monster -> Step -> Step
flytrapStrike m st =
  let g = st.game
      (result, rng') = monsterAttack g.player m g.rng
      g1 : Game
      g1 = { rng := rng' } g
      vf = g1.vfHits
      hit = case result of
              Miss => False
              _ => True
      dmg = if hit then vf + 1 else vf
      vf' = if hit then vf + 1 else vf
      hp' = g1.player.hp - dmg
      player' : Player
      player' = { hp := max 0 hp' } g1.player
      g2 : Game
      g2 = { player := player', vfHits := vf' } g1
  in if hp' <= 0
       then let g3 : Game
                g3 = { over := Just (Dead (KilledBy m.kind)) } g2
            in markHurt (event PlayerDied
                 (say WarningMsg
                   (Die True (KilledBy m.kind))
                   ({ game := g3 } st)))
       else if hit
               then markHurt (event (MonsterAttacked m.id dmg)
                      (monsterAbilityOnHit m
                        (say CombatMsg
                          (MonsterHitsYou m.kind dmg)
                          ({ game := g2 } st))))
               else if dmg > 0
                       then markHurt (event (MonsterAttacked m.id dmg)
                              (say CombatMsg
                                (MonsterMisses m.kind)
                                ({ game := g2 } st)))
                       else say CombatMsg
                              (MonsterMisses m.kind)
                              ({ game := g2 } st)

ordinaryMonsterStrike : Monster -> Step -> Step
ordinaryMonsterStrike m st =
  let g = st.game
      (result, rng') = monsterAttack g.player m g.rng
      g1 : Game
      g1 = { rng := rng' } g
  in case result of
       Miss =>
         say CombatMsg (MonsterMisses m.kind)
             ({ game := g1 } st)
       Hit dmg =>
         let hp' = g1.player.hp - dmg
             player' : Player
             player' = { hp := hp' } g1.player
             g2 : Game
             g2 = { player := player' } g1
             st' = event (MonsterAttacked m.id dmg)
                     (monsterAbilityOnHit m
                       (say CombatMsg
                         (MonsterHitsYou m.kind dmg)
                         ({ game := g2 } st)))
         in if dmg > 0 then markHurt st' else st'
       Killed dmg =>
         let player' : Player
             player' = { hp := 0 } g1.player
             g2 : Game
             g2 = { player := player'
                  , over := Just (Dead (KilledBy m.kind))
                  } g1
         in markHurt (event PlayerDied
              (say WarningMsg
                (Die True (KilledBy m.kind))
                ({ game := g2 } st)))

monsterStrike : Monster -> Step -> Step
monsterStrike m st =
  if m.kind == VenusFlytrap
     then flytrapStrike m st
     else ordinaryMonsterStrike m st

neighborCells : Coord -> List Coord
neighborCells c = map (\d => add c (delta d)) directions

||| True when the player can see `c` in `lvl` from where they stand: not
||| blind, within sight radius, and with an unobstructed line.
playerSeesCell : Game -> Level -> Coord -> Bool
playerSeesCell g lvl c =
  not (hasStatus Blinded g.player)
  && chebyshev c g.player.pos <= sightRadius
  && canSee lvl.tiles c g.player.pos

||| Move a monster one step.  Opening a closed door is reported only when
||| the player can see the opened doorway and the monster standing in it.
moveMonsterTo : Monster -> Coord -> Step -> Step
moveMonsterTo m target st =
  let lvl0 = currentLevel st.game
      opened = case tileAt lvl0.tiles target of
                 Just (Door Closed) => True
                 _ => False
      lvl1 : Level
      lvl1 = if opened
                then { tiles := setTile target (Door Open) lvl0.tiles } lvl0
                else lvl0
      moved : Monster
      moved = { pos := target } m
      noticed : Bool
      noticed = playerSeesCell st.game lvl1 target
                && not (monsterConcealed st.game moved)
      lvl' : Level
      lvl' = updateMonster m.id (\mm => { pos := target } mm) lvl1
      g' : Game
      g' = updateCurrentLevel (const lvl') st.game
      st1 : Step
      st1 = if opened && noticed
               then say SystemMsg
                      (MonsterOpensDoor m.kind)
                      ({ game := g' } st)
               else { game := g' } st
  in event (MonsterMoved m.id target) st1

chase : Monster -> Step -> Step
chase m st =
  if canStrike st.game m.pos st.game.player.pos
     then monsterStrike m st
     else let (target, rng') =
                   stepToward st.game m.pos
                     (chaseGoalWith (playerChaseRoom st.game)
                        (currentLevel st.game) m.pos
                        st.game.player.pos)
              st1 : Step
              st1 = { game := { rng := rng' } st.game } st
          in case target of
               Nothing => st1
               Just c => moveMonsterTo m c st1

pickFarthest : Coord -> List Coord -> Maybe Coord
pickFarthest from [] = Nothing
pickFarthest from (c :: cs) =
  let best = pickFarthest from cs
  in case best of
       Nothing => Just c
       Just b => if chebyshev c from > chebyshev b from then Just c else Just b

flee : Monster -> Step -> Step
flee m st =
  let options = filter (free st.game m.pos) (neighborCells m.pos)
  in case pickFarthest st.game.player.pos options of
       Nothing => st
       Just target => moveMonsterTo m target st

randomMove : Monster -> Step -> Step
randomMove m st =
  let options = filter (free st.game m.pos) (neighborCells m.pos)
      (targetOpt, rng') = pick options st.game.rng
  in case targetOpt of
       Nothing => st
       Just target =>
         let g : Game
             g = { rng := rng' } st.game
         in moveMonsterTo m target ({ game := g } st)

canRanged : Monster -> Game -> Bool
canRanged m g =
  let lvl = currentLevel g
      d = chebyshev m.pos g.player.pos
      dx = abs (m.pos.x - g.player.pos.x)
      dy = abs (m.pos.y - g.player.pos.y)
      aligned = dx == 0 || dy == 0 || dx == dy
  in d > 1 && d <= 6 && aligned
     && playerSeesCell g lvl m.pos
     && not (monsterConcealed g m)

rangedOrChase : Monster -> Step -> Step
rangedOrChase m st =
  if hasAbility FireBreath m.kind && not (isCancelled m)
     && canRanged m st.game
     then let (fires, rng') = chance 20 st.game.rng
              g : Game
              g = { rng := rng' } st.game
          in if fires
                then rangedStrike m ({ game := g } st)
                else chase m ({ game := g } st)
     else chase m st

goldPileCoords : Depth -> Game -> List Coord
goldPileCoords depth g =
  mapMaybe (\i => case i.location of
                    OnFloor d c => if i.kind == Gold && d == depth
                                      then Just c
                                      else Nothing
                    _ => Nothing)
           g.items

||| The nearest gold pile the monster can see.  Ties keep the earlier item
||| in `Game.items`, so the choice is deterministic.
nearestVisibleGold : Monster -> Game -> Maybe Coord
nearestVisibleGold m g =
  let lvl = currentLevel g
      seen = filter (\c => canSee lvl.tiles m.pos c) (goldPileCoords g.depth g)
      nearest : Maybe Coord -> List Coord -> Maybe Coord
      nearest best [] = best
      nearest Nothing (c :: cs) = nearest (Just c) cs
      nearest (Just b) (c :: cs) =
        if chebyshev c m.pos < chebyshev b m.pos
           then nearest (Just c) cs
           else nearest (Just b) cs
  in nearest Nothing seen

||| A greedy monster picks up the gold pile under its feet.
pickUpGold : Monster -> Step -> Step
pickUpGold m st =
  case find (\i => i.kind == Gold
                   && i.location == OnFloor st.game.depth m.pos)
            st.game.items of
    Nothing => st
    Just it =>
      let g' : Game
          g' = { items := map (\i => if i.id == it.id
                                       then { location := CarriedBy m.id } i
                                       else i)
                              st.game.items } st.game
      in { game := g' } st

||| `Greedy` monsters prefer visible gold over chasing the player.  They
||| attack an adjacent player first, then walk to the nearest gold pile and
||| carry it until they die.
greedyAct : Monster -> Step -> Step
greedyAct m st =
  if canStrike st.game m.pos st.game.player.pos
     then monsterStrike m st
     else case nearestVisibleGold m st.game of
            Nothing => rangedOrChase m st
            Just c =>
              if c == m.pos
                 then pickUpGold m st
                 else let (target, rng') =
                            stepToward st.game m.pos
                              (chaseGoal (currentLevel st.game) m.pos c)
                          st1 : Step
                          st1 = { game := { rng := rng' } st.game } st
                      in case target of
                           Nothing => rangedOrChase m st1
                           Just t => moveMonsterTo m t st1

||| One `wake_monster` roll for a visible, non-running monster.  The
||| original evaluates `rnd(3)` before checking `ISMEAN`, so even a
||| harmless sleeper consumes the roll.  Mean monsters wake on a nonzero
||| result (two times in three); greedy monsters wake unconditionally.
||| A stealth ring or levitation stops the mean wake, but not the roll and
||| not the greedy wake.
wakeRoll : Monster -> Game -> (Bool, Rng)
wakeRoll m g =
  let (v, rng') = uniform 3 g.rng
      blocked = hasRing RingStealth g || hasStatus Levitated g.player
      meanWake = hasAbility Mean m.kind && v /= 0 && not blocked
      greedyWake = hasAbility Greedy m.kind
  in (meanWake || greedyWake, rng')

||| The ordinary action once no status pre-empts it.
soberAct : Monster -> Step -> Step
soberAct m st =
  if (m.state == Awake || m.state == Chasing)
     && hasAbility Greedy m.kind
     then greedyAct m st
  else case m.state of
            Asleep =>
              let lvl = currentLevel st.game
                  seen = playerSeesCell st.game lvl m.pos
                         && not (monsterConcealed st.game m)
              in if seen
                    then let (wake, rng') = wakeRoll m st.game
                             g1 : Game
                             g1 = { rng := rng' } st.game
                         in if wake
                               then let lvl' : Level
                                        lvl' = updateMonster m.id
                                                 (\mm => { state := Chasing } mm) lvl
                                        g' : Game
                                        g' = updateCurrentLevel (const lvl') g1
                                        st' : Step
                                        st' = if isMimicking m
                                                 then event (MonsterWoke m.id)
                                                        ({ game := g' } st)
                                                 else event (MonsterWoke m.id)
                                                        (say CombatMsg
                                                          (MonsterWakesUp m.kind)
                                                          ({ game := g' } st))
                                    in if hasAbility Greedy m.kind
                                          then greedyAct m st'
                                          else rangedOrChase m st'
                               else { game := g1 } st
                    else st
            Fleeing =>
              let lvl = currentLevel st.game
                  lvl' : Level
                  lvl' = updateMonster m.id
                           (\mm => { state := Chasing } mm) lvl
                  g' : Game
                  g' = updateCurrentLevel (const lvl') st.game
              in chase m ({ game := g' } st)
            Awake => rangedOrChase m st
            Chasing => rangedOrChase m st

||| `chase.c` also treats phantoms ('P') and bats ('B') as intrinsically
||| confused: a phantom wanders on `rnd(5) == 0`, a bat on
||| `rnd(2) == 0`.  The order matters because the original short-circuits
||| the `ISHUH` roll before these checks.
intrinsicWander : MonsterKind -> Rng -> (Bool, Rng)
intrinsicWander Phantom g =
  let (v, g') = uniform 5 g in (v == 0, g')
intrinsicWander Bat g =
  let (v, g') = uniform 2 g in (v == 0, g')
intrinsicWander _ g = (False, g)

wantsRandomMove : Monster -> Rng -> (Bool, Rng)
wantsRandomMove m g =
  if monsterHasStatus Confused m
     then let (v, g') = uniform 5 g
          in if v /= 0 then (True, g') else intrinsicWander m.kind g'
     else intrinsicWander m.kind g

||| One random-move check from `chase.c`.  A confused monster wanders on
||| four rolls in five; an intrinsic wanderer uses its own chance.  After
||| a random move a 1-in-20 roll clears `ISHUH` (a no-op when the monster
||| has no such status, but the original still consumes the roll).
randomChaseAct : Monster -> Step -> Step
randomChaseAct m st =
  let (wander, rng') = wantsRandomMove m st.game.rng
      st1 : Step
      st1 = { game := { rng := rng' } st.game } st
  in if wander
       then let st2 = randomMove m st1
                (clear, rng'') = uniform 20 st2.game.rng
                g2 : Game
                g2 = { rng := rng'' } st2.game
            in if clear == 0
                  then { game := clearMonsterConfused m.id g2 } st2
                  else { game := g2 } st2
       else soberAct m st1

monsterAct : Monster -> Step -> Step
monsterAct m st =
  if isJust st.game.over
     then st
     else if monsterHasStatus Held m || monsterHasStatus Slowed m
             || monsterHasStatus Paralyzed m || monsterHasStatus Sleeping m
             then st
     else if monsterHasStatus Scared m
             then flee m st
     else if hasStatus Invisible st.game.player
             && not (adjacent m.pos st.game.player.pos)
             then st
     else if (m.state == Awake || m.state == Chasing)
             && hasAbility Immobile m.kind
             then if canStrike st.game m.pos st.game.player.pos
                     then monsterStrike m st
                     else st
     else if (m.state == Awake || m.state == Chasing)
             && (monsterHasStatus Confused m
                 || hasAbility Erratic m.kind)
             then randomChaseAct m st
     else soberAct m st

monsterTurn : Step -> Step
monsterTurn st =
  let ms = sortBy (\a, b => compare a.id b.id)
                  (currentLevel st.game).monsters
  in foldl act st ms
  where
    actedNow : Monster -> Step -> Step -> Bool
    actedNow before st1 st2 =
      let hpChanged = st2.game.player.hp /= st1.game.player.hp
          spoke = length st2.newMessages > length st1.newMessages
          moved = case monsterById before.id (currentLevel st2.game) of
                    Just after => after.pos /= before.pos
                    Nothing => False
      in hpChanged || spoke || moved

    revealIfActed : Monster -> Step -> Step -> Step
    revealIfActed before st1 st2 =
      if isMimicking before && actedNow before st1 st2
         then { game := revealMimic before.id st2.game } st2
         else st2

    doAct : MonsterId -> Step -> Step
    doAct mid acc =
      case monsterById mid (currentLevel acc.game) of
        Just mm => revealIfActed mm acc (monsterAct mm acc)
        Nothing => acc

    ||| One `move_monst` from the original: the ordinary action, then a
    ||| second action for a hasted monster.  Statuses are only ticked once
    ||| per monster turn, before the first action.
    oneMove : MonsterId -> Step -> Step
    oneMove mid acc =
      let acc1 = doAct mid acc
      in if isJust acc1.game.over
            then acc1
            else case monsterById mid (currentLevel acc1.game) of
                   Just mm =>
                     if monsterHasStatus Hasted mm
                        then doAct mid acc1
                        else acc1
                   Nothing => acc1

    ||| The original `runners` lets a flying monster make another whole
    ||| `move_monst` when `dist_cp` (squared Euclidean distance) is at
    ||| least 3, which is the same as "not adjacent" after the first move.
    flyingMove : MonsterId -> Step -> Step
    flyingMove mid acc =
      if isJust acc.game.over
         then acc
         else case monsterById mid (currentLevel acc.game) of
                Just mm =>
                  if hasAbility Flying mm.kind
                     && distanceSquared mm.pos acc.game.player.pos >= 3
                     then oneMove mid acc
                     else acc
                Nothing => acc

    act : Step -> Monster -> Step
    act acc m =
      if isJust acc.game.over
         then acc
         else let m' = tickMonsterStatuses m
                  m'' : Monster
                  m'' = if hasAbility Regenerate m'.kind
                           && m'.hp < m'.maxHp
                           then { hp := m'.hp + 1 } m'
                           else m'
                  lvl = currentLevel acc.game
                  lvl' : Level
                  lvl' = updateMonster m.id (const m'') lvl
                  acc1 : Step
                  acc1 = { game := updateCurrentLevel (const lvl') acc.game } acc
              in flyingMove m.id (oneMove m.id acc1)

||| Number of worn rings of the given kind, 0, 1 or 2.
countRing : RingKind -> Game -> Int32
countRing k g =
  let countOne : Maybe ItemId -> Int32 -> Int32
      countOne Nothing n = n
      countOne (Just iid) n =
        case find (\i => i.id == iid) g.items of
          Just i => if i.kind == Ring k then n + 1 else n
          Nothing => n
  in countOne g.player.rightRing (countOne g.player.leftRing 0)

||| Natural healing interval for levels 1-8, from the Rogue Vade-Mecum
||| experience table.  Levels 9+ heal 1d(level-7) every three turns.
healInterval : Int32 -> Int32
healInterval level =
  case level of
    1 => 18
    2 => 17
    3 => 15
    4 => 13
    5 => 11
    6 => 9
    7 => 7
    _ => 3

||| The heal daemon: one hit point per interval up to level 8, then
||| 1d(level-7) every three turns.  `quiet` counts consumed turns since
||| the player last lost HP; a healing event resets it.  No roll is made
||| at full health.
naturalHeal : Player -> Turn -> Rng -> (Int32, Turn, Rng)
naturalHeal p quiet rng =
  if p.hp >= p.maxHp
     then (0, quiet, rng)
     else if p.level <= 8
             then if quiet >= healInterval p.level
                     then (1, 0, rng)
                     else (0, quiet, rng)
             else if quiet >= 3
                     then let (n, rng') = roll 1 (min 14 (p.level - 7)) rng
                          in (n, 0, rng')
                     else (0, quiet, rng)

healAmount : Int32 -> Player -> Player
healAmount n p =
  if n <= 0 then p else { hp := min p.maxHp (p.hp + n) } p

||| The original `stomach()` faints with `no_command += rnd(8) + 4`.
||| `no_command` is decremented at the start of each lost turn, so the
||| player loses 4..11 actions.
public export
hungerFaintTurns : Rng -> (Int32, Rng)
hungerFaintTurns g =
  let (extra, g') = uniform 8 g
  in (cast extra + 4, g')

hungerCanFaint : Player -> Bool
hungerCanFaint p =
  not (hasStatus Fainted p)
  && not (hasStatus Sleeping p)
  && not (hasStatus Paralyzed p)

||| Advance status timers, poison, natural healing and hunger after the
||| monster turn.  A ring of regeneration heals one HP per turn (two rings
||| heal two); a single ring of slow digestion halves hunger, and two stop
||| it completely.
survivalTurn : Step -> Step
survivalTurn st =
  let r = tickSurvival st.game.player
      g1 : Game
      g1 = { player := r.player } st.game
      st1 : Step
      st1 = foldl (\s, text => say WarningMsg text s)
                  ({ game := g1 } st) r.messages
  in case r.died of
       Just cause =>
         let p : Player
             p = { hp := 0 } r.player
             g2 : Game
             g2 = { player := p, over := Just (Dead cause) } g1
         in event PlayerDied
              (say WarningMsg (Die False cause)
                ({ game := g2 } st1))
       Nothing =>
         let p0 = g1.player
             damaged = st.wasHurt || p0.hp < st.game.player.hp
             quiet0 : Turn
             quiet0 = if damaged then 0 else st.game.quietTurns + 1
             p1 : Player
             p1 = healAmount (countRing RingRegeneration g1) p0
             healRoll = naturalHeal p1 quiet0 g1.rng
             natHeal = fst healRoll
             quiet1 = fst (snd healRoll)
             rng1 = snd (snd healRoll)
             p2 : Player
             p2 = healAmount natHeal p1
             slowRings = countRing RingSlowDigestion g1
             digestRecovery : Int32
             digestRecovery =
               if slowRings >= 2 then 1
               else if slowRings == 1 && g1.turn `mod` 2 == 0 then 1
               else 0
             p3 : Player
             p3 = if digestRecovery > 0
                     -- The stomach holds up to `stomachSize`; capping the
                     -- recovery at the starting 1300 would make a full
                     -- stomach collapse when a slow-digestion ring ticks.
                     then { hunger := min stomachSize
                                       (p2.hunger + digestRecovery) } p2
                     else p2
             faintRoll = if p3.hunger <= starvingAt
                            && hungerCanFaint p3
                            then chance 20 rng1
                            else (False, rng1)
             fainted = fst faintRoll
             rng2 = snd faintRoll
             faintTurnsRoll = if fainted
                                 then hungerFaintTurns rng2
                                 else (0, rng2)
             faintTurns = fst faintTurnsRoll
             rng3 = snd faintTurnsRoll
             p4 : Player
             p4 = if fainted then addStatus Fainted faintTurns p3 else p3
             g2 : Game
             g2 = { player := p4, rng := rng3, quietTurns := quiet1 } g1
             teleportRoll = if hasRing RingTeleportation g2
                               then chance 2 g2.rng
                               else (False, g2.rng)
             teleport = fst teleportRoll
             rng' = snd teleportRoll
             g3 : Game
             g3 = { rng := rng' } g2
             st2a : Step
             st2a = { game := g3 } st1
             st2 : Step
             st2 = if fainted
                      then say WarningMsg FaintFromHunger st2a
                      else st2a
         in if teleport
               then teleportPlayer
                      (say ItemMsg RingHums st2)
               else st2

isMoveCommand : Command -> Bool
isMoveCommand (Move _) = True
isMoveCommand _ = False

ringSearch : Nat -> Step -> Step
ringSearch Z st = st
ringSearch (S k) st =
  let (st1, _) = searchDoors st
      (st2, _) = searchTraps st1
  in ringSearch k st2

||| A ring of searching performs a free search after each successful move,
||| once per worn ring, as in 5.4.4's `domove`.
ringSearchAfterMove : Step -> Step
ringSearchAfterMove st =
  if isJust st.game.over
     then st
     else ringSearch (cast (countRing RingSearching st.game)) st

advanceTurn : Step -> Step
advanceTurn st =
  let g = st.game
      g' : Game
      g' = { turn := g.turn + 1 } g
  in { game := g' } st

refresh : Step -> Step
refresh st =
  let g = st.game
      lvl = currentLevel g
      vis = if hasStatus Blinded g.player
               then computeBlinded lvl.tiles lvl.rooms g.player.pos
               else compute lvl.tiles lvl.rooms g.player.pos
      explored = union lvl.explored vis
      lvl' : Level
      lvl' = { explored := explored } lvl
      g1 : Game
      g1 = updateCurrentLevel (const lvl') g
      g2 : Game
      g2 = { visible := vis } g1
  in { game := g2 } st

public export
step : Command -> Game -> Outcome
step cmd g =
  case g.over of
    Just _ => MkOutcome g [] [] False
    Nothing =>
      let st0 = MkStep g [] [] False False
          incapacitated = hasStatus Sleeping g.player
                          || hasStatus Paralyzed g.player
                          || hasStatus Fainted g.player
          st1 = if incapacitated
                   then consume (say WarningMsg
                          (if hasStatus Sleeping g.player
                              then YouAreAsleep
                              else if hasStatus Fainted g.player
                                      then FaintFromHunger
                                      else YouAreParalyzed) st0)
                   else playerAction cmd st0
          changed = st1.game.depth /= g.depth
          moved = st1.game.player.pos /= g.player.pos || changed
          st2 = if st1.consumed
                   then let st2a0 = advanceTurn st1
                            st2a = if isMoveCommand cmd && moved && not changed
                                      then ringSearchAfterMove st2a0
                                      else st2a0
                            monstersAct =
                              not (hasStatus Hasted st2a.game.player
                                   && st2a.game.turn `mod` 2 == 0)
                            st2b = if changed || not monstersAct
                                      then st2a
                                      else monsterTurn st2a
                            st2c = if isJust st2b.game.over
                                      then st2b
                                      else survivalTurn st2b
                        in refresh st2c
                   else st1
      in MkOutcome st2.game (reverse st2.newMessages) (reverse st2.events)
                   st2.consumed
