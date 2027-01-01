import { WorkspaceFilePath } from './WorkspaceFiles';

/** Maps the private preview origin to workspace-relative files. */
export class WorkspacePageOrigin {
    static readonly prefix: string = 'https://alma-workspace.local/';

    static isWorkspaceURL(url: string): boolean {
        return url.startsWith(WorkspacePageOrigin.prefix);
    }

    static isHTML(path: string): boolean {
        return /\.html?$/i.test(path);
    }

    static isSVG(path: string): boolean {
        return /\.svg$/i.test(path);
    }

    static isSvgFrameRequest(url: string): boolean {
        return WorkspacePageOrigin.isWorkspaceURL(url) && url.includes('?__alma_svg_frame=1');
    }

    static frameUrl(path: string): string | undefined {
        const url = WorkspacePageOrigin.url(path);
        return url === undefined ? undefined : `${url}?__alma_svg_frame=1`;
    }

    static url(path: string): string | undefined {
        const encoded = WorkspaceFilePath.encode(path);
        return encoded === undefined ? undefined : WorkspacePageOrigin.prefix + encoded;

    }

    static requestPath(url: string): string | undefined {
        if (!WorkspacePageOrigin.isWorkspaceURL(url)) return undefined;
        const tail = url.substring(WorkspacePageOrigin.prefix.length).split(/[?#]/, 1)[0];
        try {
            const segments = tail.split('/').map((segment: string) => decodeURIComponent(segment));
            if (segments.some((segment: string) => segment.includes('/'))) return undefined;
            const path = segments.join('/');
            return WorkspaceFilePath.encode(path) === undefined ? undefined : path;

        } catch {
            return undefined;

        }
    }

    /** The mobile clients frame standalone SVGs in a centered, fitted page. */
    static svgFrame(name: string): string {
        const src = encodeURIComponent(name);
        return '<!doctype html><html><head><meta charset="utf-8">' +
            '<meta name="viewport" content="width=device-width,initial-scale=1">' +
            '<style>html,body{margin:0;height:100%;background:#fff}' +
            'body{display:flex;align-items:center;justify-content:center}' +
            'img{max-width:100%;max-height:100%;object-fit:contain}</style></head>' +
            `<body><img src="${src}"></body></html>`;
    }

    static isTextual(mime: string): boolean {
        return mime.startsWith('text/') || mime === 'application/json' ||
            mime === 'application/xml' || mime === 'image/svg+xml';
    }

    static desktopViewport(): string {
        return '(function(){var m=document.querySelector(\'meta[name="viewport"]\');' +
            'if(!m){m=document.createElement(\'meta\');m.name=\'viewport\';(document.head||document.documentElement).appendChild(m);}' +
            'm.setAttribute(\'content\',\'width=1280\');})();';
    }

    static mimeType(path: string): string {
        const dot = path.lastIndexOf('.');
        const ext = dot < 0 ? '' : path.substring(dot + 1).toLowerCase();
        if (ext === 'html' || ext === 'htm') return 'text/html';
        if (ext === 'js' || ext === 'mjs' || ext === 'cjs') return 'text/javascript';
        if (ext === 'css') return 'text/css';
        if (ext === 'json' || ext === 'map') return 'application/json';
        if (ext === 'svg') return 'image/svg+xml';
        if (ext === 'png') return 'image/png';
        if (ext === 'jpg' || ext === 'jpeg') return 'image/jpeg';
        if (ext === 'gif') return 'image/gif';
        if (ext === 'webp') return 'image/webp';
        if (ext === 'avif') return 'image/avif';
        if (ext === 'ico') return 'image/x-icon';
        if (ext === 'wasm') return 'application/wasm';
        if (ext === 'woff') return 'font/woff';
        if (ext === 'woff2') return 'font/woff2';
        if (ext === 'ttf') return 'font/ttf';
        if (ext === 'otf') return 'font/otf';
        if (ext === 'mp4' || ext === 'm4v') return 'video/mp4';
        if (ext === 'webm') return 'video/webm';
        if (ext === 'mp3') return 'audio/mpeg';
        if (ext === 'wav') return 'audio/wav';
        if (ext === 'txt' || ext === 'md' || ext === 'csv') return 'text/plain';
        if (ext === 'xml') return 'application/xml';
        return 'application/octet-stream';

    }
}
