/**
 * The short copy used by the turn rail, kept beside the port until Harmony's
 * string resources cover the same phone-only labels.
 *
 * English is the source. Simplified Chinese follows the iOS/Android values;
 * the title and state of a lead thread come from the report itself.
 */
export class TurnRailStrings {
  static attachment(zh: boolean): string {
    return zh ? '附件' : 'Attachment';
  }

  static yourMessages(zh: boolean): string {
    return zh ? '你发的消息' : 'Your Messages';
  }

  static operationBrief(zh: boolean): string {
    return zh ? '作战简报' : 'Operation brief';
  }

  static operationUpdate(zh: boolean): string {
    return zh ? '行动通知' : 'Operation update';
  }

  static threadReport(zh: boolean): string {
    return zh ? '线程回报' : 'Thread report';
  }

  static threadsReported(count: number, zh: boolean): string {
    return zh ? `${count} 个线程有了结果` : `${count} threads reported`;
  }

  static leadState(state: string, zh: boolean): string {
    if (zh) {
      switch (state) {
        case 'starting': return '启动中';
        case 'working': return '进行中';
        case 'needs_you': return '等你回复';
        case 'done': return '已完成';
        case 'idle': return '空闲';
        case 'error': return '出错';
        case 'stopped': return '已停止';
        case 'missing': return '已关闭';
        case 'review': return '待审';
        case 'merging': return '合并中';
        case 'settled': return '已了结';
        default: return state;
      }
    }
    switch (state) {
      case 'starting': return 'Starting';
      case 'working': return 'Working';
      case 'needs_you': return 'Needs you';
      case 'done': return 'Done';
      case 'idle': return 'Idle';
      case 'error': return 'Error';
      case 'stopped': return 'Stopped';
      case 'missing': return 'Gone';
      case 'review': return 'In review';
      case 'merging': return 'Merging';
      case 'settled': return 'Settled';
      default: return state;
    }
  }
}
