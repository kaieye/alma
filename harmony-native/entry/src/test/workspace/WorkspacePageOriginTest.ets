import { describe, it, expect } from '@ohos/hypium';
import { WorkspacePageOrigin } from '../../main/ets/core/workspace/WorkspacePageOrigin';

export default function workspacePageOriginTest() {
    describe('Workspace page origin', () => {
        it('maps encoded workspace paths and ignores query and fragment', 0, () => {
            const url = WorkspacePageOrigin.url('docs/a #1.html');
            expect(url).assertEqual('https://alma-workspace.local/docs/a%20%231.html');
            expect(WorkspacePageOrigin.requestPath((url ?? '') + '?v=1#part')).assertEqual('docs/a #1.html');

        });
        it('rejects unsafe paths and other origins', 0, () => {
            expect(WorkspacePageOrigin.url('../secret')).assertUndefined();
            expect(WorkspacePageOrigin.requestPath('https://alma-workspace.local/%2e%2e/secret')).assertUndefined();
            expect(WorkspacePageOrigin.requestPath('https://alma-workspace.local/a%2fb')).assertUndefined();
            expect(WorkspacePageOrigin.requestPath('https://alma-workspace.local/a%5cb')).assertUndefined();
            expect(WorkspacePageOrigin.requestPath('https://alma-workspace.local/%00')).assertUndefined();
            expect(WorkspacePageOrigin.requestPath('https://alma-workspace.local/%zz')).assertUndefined();
            expect(WorkspacePageOrigin.requestPath('https://alma-workspace.local.evil/a')).assertUndefined();

        });
        it('assigns types needed by page resources', 0, () => {
            expect(WorkspacePageOrigin.mimeType('app.MJS')).assertEqual('text/javascript');
            expect(WorkspacePageOrigin.mimeType('style.css')).assertEqual('text/css');
            expect(WorkspacePageOrigin.mimeType('art.svg')).assertEqual('image/svg+xml');
            expect(WorkspacePageOrigin.mimeType('font.woff2')).assertEqual('font/woff2');
            expect(WorkspacePageOrigin.mimeType('unknown')).assertEqual('application/octet-stream');

        });
    });
}