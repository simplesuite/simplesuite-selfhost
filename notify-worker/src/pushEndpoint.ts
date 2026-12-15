export function allowedPushEndpoint(endpoint: string): string | undefined {
    try {
        const url = new URL(endpoint);
        if (url.protocol !== 'https:' || url.username || url.password || url.port || url.hash) return;

        const host = url.hostname;
        const allowed = host === 'fcm.googleapis.com' ||
            host === 'updates.push.services.mozilla.com' ||
            host.endsWith('.push.apple.com') ||
            host.endsWith('.notify.windows.com');
        if (allowed) return url.href;
    } catch {
        return undefined;
    }
}
