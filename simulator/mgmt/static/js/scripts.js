// Highlight the current section in the sticky "Contents" nav of guide pages.
window.addEventListener('DOMContentLoaded', () => {
    if (document.querySelector('#navStick')) {
        new bootstrap.ScrollSpy(document.body, { target: '#navStick', rootMargin: '0px 0px -45%' });
    }
});
