import docsearch from '@docsearch/js/docsearch';
import Plausible from 'plausible-tracker'
import '@docsearch/css';
import 'prismjs/themes/prism.css';
import '../css/style.css';
import 'prismjs';
import 'prismjs/components/prism-markup-templating';
import 'prismjs/components/prism-php';
import 'prismjs/components/prism-bash';
import 'prismjs/components/prism-json';
import 'prismjs/components/prism-json5';
import 'prismjs/components/prism-javascript';

function processQuery(query) {
    var parts = query.split(' ');

    parts = parts.map(function (part, index) {
        var word = part.trim();

        // quote --foo args so they are not parsed as negations but rather return actual results
        if (word.length >= 2 && word[0] === '-' && word[1] === '-') {
            word = '"' + word + (index === parts.length - 1 ? '' : '"');
        }
        // quote -x args
        if (word.length == 2 && word[0] === '-') {
            word = '"' + word + (index === parts.length - 1 ? '' : '"');
        }

        return word;
    });

    return parts.join(' ');
}

if (document.getElementById('docsearch')) {
    docsearch({
        container: '#docsearch',
        appId: 'DLYN25JSFJ',
        indices: ['getcomposer'],
        apiKey: '59b32c5fdb7d9198939d01eebcc4ecab',
        transformSearchClient: (searchClient) => {
          return {
            ...searchClient,
            search: (spec) => {
                spec.requests.forEach((request) => {
                    if (typeof request.query === 'string') {
                        request.query = processQuery(request.query);
                    }
                });

                return searchClient.search(spec);
            }
          };
        },
    });
}

const pageToc = document.querySelector('.page-toc');
if (pageToc) {
    // collapsed by default where it sits above the content instead of in a sidebar
    const narrow = window.matchMedia('(max-width: 899px)');
    const syncOpen = () => { pageToc.open = !narrow.matches; };
    syncOpen();
    narrow.addEventListener('change', syncOpen);

    const links = Array.from(pageToc.querySelectorAll('a[href^="#"]'));
    const sections = links
        .map((link) => ({link, heading: document.getElementById(decodeURIComponent(link.hash.slice(1)))}))
        .filter((section) => section.heading);
    const header = document.querySelector('.site-header');
    let active = null;
    let scheduled = false;

    const highlight = () => {
        scheduled = false;
        const offset = (getComputedStyle(header).position === 'sticky' ? header.offsetHeight : 0) + 24;
        let current = null;
        for (const section of sections) {
            if (section.heading.getBoundingClientRect().top > offset) {
                break;
            }
            current = section.link;
        }
        if (current === active) {
            return;
        }
        active = current;

        pageToc.querySelectorAll('.active, .open').forEach((el) => el.classList.remove('active', 'open'));
        if (!current) {
            return;
        }
        current.classList.add('active');
        for (let li = current.closest('li'); li; li = li.parentElement.closest('li')) {
            li.classList.add('open');
        }

        // keep the active entry in view without scrollIntoView, which would also scroll the page
        if (pageToc.scrollHeight > pageToc.clientHeight) {
            const top = current.getBoundingClientRect().top - pageToc.getBoundingClientRect().top;
            if (top < 40 || top > pageToc.clientHeight - 60) {
                pageToc.scrollTop += top - pageToc.clientHeight / 3;
            }
        }
    };

    window.addEventListener('scroll', () => {
        if (!scheduled) {
            scheduled = true;
            requestAnimationFrame(highlight);
        }
    }, {passive: true});
    highlight();
}

const docsNavActive = document.querySelector('.docs-nav a.active');
if (docsNavActive) {
    const nav = docsNavActive.closest('.docs-nav');
    if (nav.scrollHeight > nav.clientHeight) {
        nav.scrollTop = docsNavActive.offsetTop - nav.clientHeight / 2;
    }
}

const plausible = Plausible({
  domain: 'getcomposer.org',
  apiHost: 'https://getcomposer.org',
});
plausible.trackPageview();
