const fs = require('fs');
const https = require('https');
const path = require('path');

const url = 'https://raw.githubusercontent.com/raphaellepuschitz/SVG-World-Map/master/src/world-states-provinces.svg';
const dest = path.join(__dirname, 'assets', 'world_subdivisions.svg');

console.log('Downloading subnational world SVG from GitHub (src)...');
const file = fs.createWriteStream(dest);

const options = {
    headers: {
        'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36'
    }
};

https.get(url, options, (response) => {
    if (response.statusCode !== 200) {
        console.error(`Failed to download: ${response.statusCode} - ${response.statusMessage}`);
        return;
    }
    response.pipe(file);
    file.on('finish', () => {
        file.close();
        console.log('Download complete! Saved to ' + dest);
    });
}).on('error', (err) => {
    fs.unlink(dest, () => {});
    console.error('Error during download: ' + err.message);
});
