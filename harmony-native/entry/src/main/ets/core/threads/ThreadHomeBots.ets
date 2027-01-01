import { AvatarStyle, BotRoom, PersonalBot } from '../personal/PersonalModels';

export class ThreadHomeFace {
  key: string = '';
  name: string = '';
  mark: string = '';
  color: string = '';
  threadId: string = '';
  bot: PersonalBot | undefined = undefined;
  room: BotRoom | undefined = undefined;
  personal: boolean = false;
}

/** Present the same bot chats in one place, while allowing search to find them. */
export class ThreadHomeBots {
  static listed(bots: PersonalBot[]): boolean {
    return bots.some((bot: PersonalBot) => bot.enabled);
  }

  static cardIds(bots: PersonalBot[], rooms: BotRoom[]): Set<string> {
    const ids = new Set<string>();
    if (ThreadHomeBots.listed(bots)) {
      for (const bot of bots) {
        if (bot.enabled && !bot.isDefault && bot.threadId.length > 0) {
          ids.add(bot.threadId);
        }
      }
      for (const room of rooms) {
        ids.add(room.threadId);
      }
    }
    return ids;
  }

  static faces(bots: PersonalBot[], rooms: BotRoom[], activity: Map<string, number>,
    personal: boolean, showBots: boolean, arranged: boolean = false): ThreadHomeFace[] {
    const head: ThreadHomeFace[] = [];
    const rest: ThreadHomeFace[] = [];
    if (personal) {
      const face = ThreadHomeBots.botFace(PersonalBot.companion(bots));
      face.personal = true;
      head.push(face);
    }
    if (showBots) {
      for (const bot of bots) {
        if (bot.enabled && !bot.isDefault) {
          rest.push(ThreadHomeBots.botFace(bot));
        } else if (bot.enabled && !personal) {
          head.push(ThreadHomeBots.botFace(bot));
        }
      }
      for (const room of rooms) {
        const face = new ThreadHomeFace();
        face.room = room;
        face.key = `room-${room.threadId}`;
        face.name = room.title;
        face.mark = '#';
        face.threadId = room.threadId;
        rest.push(face);
      }
    }
    if (arranged) {
      const orderedBots = rest.filter((face: ThreadHomeFace) => face.bot !== undefined);
      const activeRooms = rest.filter((face: ThreadHomeFace) => face.room !== undefined);
      activeRooms.sort((a: ThreadHomeFace, b: ThreadHomeFace) =>
        (activity.get(b.threadId) ?? -1) - (activity.get(a.threadId) ?? -1));
      return head.concat(orderedBots, activeRooms);
    }
    rest.sort((a: ThreadHomeFace, b: ThreadHomeFace) =>
      (activity.get(b.threadId) ?? -1) - (activity.get(a.threadId) ?? -1));
    return head.concat(rest);
  }

  private static botFace(bot: PersonalBot): ThreadHomeFace {
    const face = new ThreadHomeFace();
    face.bot = bot;
    face.key = `bot-${bot.id}`;
    face.name = bot.name;
    face.mark = AvatarStyle.label(bot.avatar, bot.name);
    face.color = bot.color;
    face.threadId = bot.threadId;
    return face;
  }
}
