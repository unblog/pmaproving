#!/bin/bash
#
#    $file:pmaproving.sh created 2025-05-30 12:19 PM CEST
#    $Id:don
#
#    Don Matteo <think@unblog.ch> May 30, 2025.
#    Copyright(c) 2010-2025 A-Enterprise GmbH.
#    https://think.unblog.ch
#
#    Released under the GNU General Public License WITHOUT ANY WARRANTY.
#    See LICENSE.TXT for details.
#
#    vim: expandtab sw=4 ts=4 sts=4:
#
set -euo pipefail
#################### SETTINGS ####################
# Note. default user 'pma' use for database access
MYUSER="pma" # USERID TO ACCESS DATABASE PHMYADMIN
MYPASS="secret123" # USER PASSWORD ACCESS DATABASE
DATABASE="phpmyadmin" # TO CREATE DEFAULT DATABASE
SOURCE="https://www.phpmyadmin.net/downloads/phpMyAdmin-latest-all-languages.zip"
################## END SETTINGS ##################
#
## PREPARE REQUIREMENTS
for pkg in unzip curl; do
    if ! dpkg -s "$pkg" >/dev/null 2>&1; then
        apt install -y "$pkg"
    fi
done

## DOWNLOAD PACKAGE AND UNPACKING
for pkg in unzip curl; do
    if ! dpkg -s "$pkg" >/dev/null 2>&1; then
        apt install -y "$pkg"
    fi
done

## DOWNLOAD PACKAGE AND UNPACKING
cd /usr/share
echo "Download $SOURCE"
curl -fsSL --retry 20 -o phpmyadmin-latest.zip "$SOURCE"

# Temporarily disable pipefail to avoid SIGPIPE from 'head -n 1'
set +o pipefail
unpacked_dir=$(zipinfo -1 phpmyadmin-latest.zip | head -n 1 | cut -d/ -f1)
set -o pipefail

if [ -z "$unpacked_dir" ]; then
    echo "Error: Could not determine directory name inside phpmyadmin-latest.zip" >&2
    exit 1
fi

echo "Unpack phpmyadmin-latest.zip ($unpacked_dir)"
unzip -q -o phpmyadmin-latest.zip

# Remove existing directory cleanly to prevent nested moves on re-runs
rm -rf /usr/share/phpmyadmin
echo "Rename $unpacked_dir to phpmyadmin"
mv "$unpacked_dir" /usr/share/phpmyadmin
rm -f phpmyadmin-latest.zip

chmod -R 0755 /usr/share/phpmyadmin
mkdir -p /usr/share/phpmyadmin/tmp/
chown -R www-data:www-data /usr/share/phpmyadmin/tmp/

## CREATE APACHE CONFIG
echo "Create Apache configuration"
cat << EOF > /etc/apache2/conf-available/phpmyadmin.conf
Alias /phpmyadmin /usr/share/phpmyadmin

<Directory /usr/share/phpmyadmin>
    Options SymLinksIfOwnerMatch
    DirectoryIndex index.php
</Directory>

<Directory /usr/share/phpmyadmin/templates>
    Require all denied
</Directory>
<Directory /usr/share/phpmyadmin/libraries>
    Require all denied
</Directory>
<Directory /usr/share/phpmyadmin/setup/lib>
    Require all denied
</Directory>
EOF

# Syntax check, enable and reload config safely
echo "Check Apache configuration"
a2enconf -q phpmyadmin
apachectl -t && systemctl reload apache2

## CREATE DATABASE, USER CREDENTIALS AND TABLES
echo "Create phpmyadmin database, grant user access and import tables"
SQL_COMMANDS=$(cat << EOF
CREATE DATABASE IF NOT EXISTS \`${DATABASE}\` DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER IF NOT EXISTS '${MYUSER}'@'localhost' IDENTIFIED BY '${MYPASS}';
ALTER USER '${MYUSER}'@'localhost' IDENTIFIED BY '${MYPASS}';
GRANT ALL PRIVILEGES ON \`${DATABASE}\`.* TO '${MYUSER}'@'localhost';
FLUSH PRIVILEGES;
EOF
)

# If /root/.my.cnf exists then it won't ask for root password
if [ -f /root/.my.cnf ]; then
    mysql -e "$SQL_COMMANDS"
    mysql "${DATABASE}" < /usr/share/phpmyadmin/sql/create_tables.sql
else
    echo "Please enter root user MySQL password!"
    echo "Note: password will be hidden when typing"
    read -rsp "Password: " rootpasswd
    echo ""
    mysql -uroot -p"${rootpasswd}" -e "$SQL_COMMANDS"
    mysql -uroot -p"${rootpasswd}" "${DATABASE}" < /usr/share/phpmyadmin/sql/create_tables.sql
fi

## CONFIGURE PHPMYADMIN
echo "Generate config.inc.php"
randomBlowfishSecret=$(php -r 'echo bin2hex(random_bytes(32));')
sed -e "s|cfg\['blowfish_secret'\] = ''|cfg['blowfish_secret'] = sodium_hex2bin('$randomBlowfishSecret')|" \
    /usr/share/phpmyadmin/config.sample.inc.php > /usr/share/phpmyadmin/config.inc.php

# Activate and set controluser & controlpass
sed -i "/^\/\/ \$cfg\['Servers'\]\[\$i\]\['controluser'\]/ {
    s|^// ||;
    s|'pma'|'${MYUSER//&/\\&}'|;
}" /usr/share/phpmyadmin/config.inc.php

sed -i "/^\/\/ \$cfg\['Servers'\]\[\$i\]\['controlpass'\]/ {
    s|^// ||;
    s|'pmapass'|'${MYPASS//&/\\&}'|;
}" /usr/share/phpmyadmin/config.inc.php

# Change MaxRows
sed -i "/^\/\/\$cfg\['MaxRows'\] = 50;/ s|^//||" /usr/share/phpmyadmin/config.inc.php

# Restrict permissions on config.inc.php containing secrets
chown root:www-data /usr/share/phpmyadmin/config.inc.php
chmod 0640 /usr/share/phpmyadmin/config.inc.php

echo "Provisioning Finish!"
echo "Note: Sign in to phpMyAdmin using your MariaDB credentials."
echo "http://localhost/phpmyadmin/"