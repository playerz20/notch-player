(function (request) {
    if (location.origin !== "https://soundcloud.com" && location.origin !== "https://www.soundcloud.com") {
        return null;
    }

    const controls = document.querySelector(".playControls");
    const badge = controls?.querySelector(".playbackSoundBadge");
    const link = badge?.querySelector(".playbackSoundBadge__titleLink");
    const play = controls?.querySelector(".playControl");
    if (!link || !play) return null;

    const id = new URL(link.href, location.origin).pathname;
    const documentID = String(performance.timeOrigin);
    const meta = navigator.mediaSession?.metadata;
    const title = (link.getAttribute("title") || link.querySelector("span[aria-hidden='true']")?.textContent ||
        link.querySelector("span:not(.sc-visuallyhidden)")?.textContent || meta?.title || link.textContent).trim();
    if (id === "/" || !title) return null;

    const timeline = controls.querySelector(".playbackTimeline");
    const progress = timeline?.querySelector(".playbackTimeline__progressWrapper");

    function timeFrom(selector) {
        const label = timeline?.querySelector(selector);
        const text = label?.querySelector("[aria-hidden='true']")?.textContent || label?.textContent;
        const clock = text?.match(/\d+(?::\d{2}){1,2}/)?.[0];
        return clock ? clock.split(":").reduce((total, part) => total * 60 + Number(part), 0) : null;
    }

    function progressValue(name) {
        const value = progress?.getAttribute(name);
        return value && Number.isFinite(Number(value)) ? Number(value) : null;
    }

    const displayedDuration = progressValue("aria-valuemax") ?? timeFrom(".playbackTimeline__duration");
    const audio = [...document.querySelectorAll("audio")].find(element =>
        Number.isFinite(element.duration) && element.duration > 0 &&
        (displayedDuration === null ? !element.paused : Math.abs(element.duration - displayedDuration) < 2)
    );
    const duration = audio?.duration ?? displayedDuration;
    const position = audio?.currentTime ?? progressValue("aria-valuenow") ?? timeFrom(".playbackTimeline__timePassed");
    const bounds = progress?.getBoundingClientRect();
    const canUseTimeline = timeline?.classList.contains("is-scrubbable") && bounds?.width > 0;
    const canSeek = duration > 0 && Number.isFinite(position) && Boolean(audio?.seekable.length || canUseTimeline);

    if (request) {
        if (request.id !== id || request.document !== documentID) return false;
        if (request.action === "seek") {
            if (!canSeek || !Number.isFinite(request.seconds)) return false;
            const seconds = Math.max(0, Math.min(request.seconds, duration));
            if (audio?.seekable.length) {
                audio.currentTime = seconds;
            } else {
                const coordinates = {
                    view: window, bubbles: true, cancelable: true, button: 0,
                    clientX: bounds.left + Math.floor(bounds.width * seconds / duration),
                    clientY: bounds.top + bounds.height / 2
                };
                progress.dispatchEvent(new MouseEvent("mousedown", { ...coordinates, buttons: 1 }));
                progress.dispatchEvent(new MouseEvent("mouseup", coordinates));
            }
            return true;
        }
        const buttons = {
            "playpause": play,
            "previous track": controls.querySelector(".skipControl__previous"),
            "next track": controls.querySelector(".skipControl__next")
        };
        const button = buttons[request.action];
        if (!button || button.disabled || button.classList.contains("disabled") ||
            button.getAttribute("aria-disabled") === "true") return false;
        button.click();
        return true;
    }

    const art = badge.querySelector(".sc-artwork") || badge.querySelector(".playbackSoundBadge__avatar");
    const background = art ? getComputedStyle(art).backgroundImage.match(/^url\(["']?(.*?)["']?\)$/)?.[1] : null;
    const cover = background || art?.querySelector("img")?.src || meta?.artwork?.at(-1)?.src;
    let artworkURL = null;
    if (cover) {
        try {
            const url = new URL(cover, location.origin);
            if (url.protocol === "https:" && url.hostname.endsWith(".sndcdn.com")) artworkURL = url.href;
        } catch {}
    }
    return JSON.stringify({
        id, document: documentID, title,
        artist: badge.querySelector(".playbackSoundBadge__lightLink")?.textContent?.trim() || meta?.artist || "",
        artworkURL, playing: play.classList.contains("playing") || audio?.paused === false,
        duration, position, canSeek
    });
})
