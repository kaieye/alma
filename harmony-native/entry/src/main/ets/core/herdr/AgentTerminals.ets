/** Which side of a pane a new terminal opens on, in herdr's words. */
export enum TerminalSide {
  Right = 'right',
  Down = 'down'
}

export class AgentTerminalActions {
  static readonly needsUpdate: string = 'Update Alma on your computer to do this from here.';

  static splitParams(beside: string, side: TerminalSide, cwd?: string): Record<string, Object> {
    const params: Record<string, Object> = {};
    params['target_pane_id'] = beside;
    params['direction'] = side;
    params['focus'] = false;
    if (cwd !== undefined && cwd.length > 0) params['cwd'] = cwd;
    return params;
  }

  static closeBody(paneID: string): Record<string, Object> {
    const body: Record<string, Object> = {};
    body['pane'] = paneID;
    body['session_record'] = false;
    return body;
  }

  static closeIsOutdated(status: number, message: string): boolean {
    return status === 404 && message.length === 0;
  }
}
