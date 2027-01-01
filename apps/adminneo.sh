#!/bin/bash

# T&M Hansson IT AB © - 2027, https://www.hanssonit.se/

true
SCRIPT_NAME="AdminNeo"
SCRIPT_EXPLAINER="AdminNeo is a full-featured database management tool written in PHP.
It's a continuation of AdminNeo development after the legacy Evo fork was archived.
More info: https://www.adminneo.org"
# shellcheck source=lib.sh
source /var/scripts/fetch_lib.sh

# Check for errors + debug code and abort if something isn't right
# 1 = ON
# 0 = OFF
DEBUG=0
debug_mode

# Check if root
root_check

# Check if adminneo is already installed
if ! is_this_installed adminer && [ ! -f "$ADMINNEODIR/adminneo.php" ]
then
    # Ask for installing
    install_popup "$SCRIPT_NAME"
else
    # Ask for removal or reinstallation
    reinstall_remove_menu "$SCRIPT_NAME"
fi

# Check if the version is available before anything is removed
if [ "$REINSTALL_REMOVE" != "Uninstall" ] && ! ADMINNEO_VERSION=$(get_adminneo_version)
then
    msg_box "Could not get the latest version of AdminNeo from GitHub, please try again in an hour."
    exit 1
fi

if [ -n "$REINSTALL_REMOVE" ]
then
    # Removal
    check_external_ip # Check that the script can see the external IP (apache fails otherwise)
    a2dissite adminneo.conf
    check_command restart_webserver
    rm -f $ADMINNEO_CONF
    rm -rf $ADMINNEODIR

    # Cleanup of legacy Adminer files if they still exist
    if [ -f "$LEGACY_ADMINER_CONF" ] || [ -f "$LEGACY_ADMINER_CONF_ENABLED" ] || [ -d "$LEGACY_ADMINERDIR" ]
    then
        print_text_in_color "$ICyan" "Removing legacy Adminer files..."
        a2disconf adminer.conf >/dev/null 2>&1
        a2dissite adminer.conf >/dev/null 2>&1
        rm -f /etc/apache2/sites-available/adminer.conf
        rm -f /etc/apache2/sites-enabled/adminer.conf
        rm -rf /usr/share/adminer
        check_command apt-get purge adminer -y
    fi

    check_command restart_webserver
    # Show successful uninstall if applicable
    removal_popup "$SCRIPT_NAME"
fi

# Check that the script can see the external IP (apache fails otherwise)
check_external_ip

# Check distribution and version
check_distro_version

# Install Apache2
install_if_not apache2
a2enmod headers
a2enmod rewrite
a2enmod ssl

# The legacy Evo project has been archived, switching to AdminNeo (www.adminneo.org)
# See: https://github.com/adminneo-org/adminneo
ADMINNEO_URL="https://www.adminneo.org/files/${ADMINNEO_VERSION}/pgsql_en_default"
print_text_in_color "$ICyan" "Downloading AdminNeo version ${ADMINNEO_VERSION}..."
if ! curl_to_dir "$ADMINNEO_URL" "adminneo-${ADMINNEO_VERSION}.php" "$ADMINNEODIR"
then
    msg_box "Failed to download AdminNeo. The download URL may have changed.
    
Please report this issue to: $ISSUES

Attempted to download from:
$ADMINNEO_URL/adminneo-${ADMINNEO_VERSION}.php"
    exit 1
fi

# Rename to standard adminneo.php name
if [ -f "$ADMINNEODIR/adminneo-${ADMINNEO_VERSION}.php" ]
then
    mv "$ADMINNEODIR/adminneo-${ADMINNEO_VERSION}.php" "$ADMINNEODIR/adminneo.php"
elif [ -f "$ADMINNEODIR/adminerneo-${ADMINNEO_VERSION}-pgsql.php" ]
then
    # Fallback for old naming if somehow still exists
    mv "$ADMINNEODIR/adminerneo-${ADMINNEO_VERSION}-pgsql.php" "$ADMINNEODIR/adminneo.php"
else
    msg_box "Failed to find downloaded AdminNeo file. Please report this to $ISSUES"
    exit 1
fi

print_text_in_color "$IGreen" "AdminNeo ${ADMINNEO_VERSION} successfully downloaded!"

# Get PHP version for the conf file
check_php

# shellcheck disable=2154

# Add ability to add plugins easily
cat << ADMINNEO_CREATE_PLUGIN > "$ADMINNEO_CONF_PLUGIN"
<?php
function adminer_object() {
    // required to run any plugin
    include_once "./plugins/plugin.php";

    // autoloader
    foreach (glob("plugins/*.php") as $filename) {
        include_once "./$filename";
    }

    // enable extra drivers just by including them
    //~ include "./plugins/drivers/simpledb.php";

    $plugins = array(
        // specify enabled plugins here
        new AdminerDumpXml(),
        new AdminerTinymce(),
        new AdminerFileUpload("data/"),
        new AdminerSlugify(),
        new AdminerTranslation(),
        new AdminerForeignSystem(),
    );

    /* It is possible to combine customization and plugins:
    class AdminerCustomization extends AdminerPlugin {
    }
    return new AdminerCustomization($plugins);
    */

    return new AdminerPlugin($plugins);
}

// include the AdminNeo runtime
include "./adminneo.php";
ADMINNEO_CREATE_PLUGIN

cat << ADMINNEO_CREATE > "$ADMINNEO_CONF"
 <VirtualHost *:80>
     RewriteEngine On
     RewriteRule ^(.*)$ https://%{HTTP_HOST}$1:9443 [R=301,L]
 </VirtualHost>

Listen 9443

<VirtualHost *:9443>
    Header add Strict-Transport-Security: "max-age=15768000;includeSubdomains"

    # Modern configuration
    SSLEngine               on
    SSLCompression          off
    SSLProtocol             -all +TLSv1.3
    SSLHonorCipherOrder     off
    SSLSessionTickets       off
    ServerSignature         off

    # Logs
    LogLevel warn
    CustomLog \${APACHE_LOG_DIR}/access.log combined
    ErrorLog \${APACHE_LOG_DIR}/error.log

    # This is needed to redirect access on http://$ADDRESS:9443/ to https://$ADDRESS:9443/
    ErrorDocument 400 https://$ADDRESS:9443/

### YOUR SERVER ADDRESS ###
#    ServerAdmin admin@example.com
#    ServerName adminneo.example.com

### SETTINGS ###
    <FilesMatch "\.php$">
        SetHandler "proxy:unix:/run/php/php$PHPVER-fpm.nextcloud.sock|fcgi://localhost"
    </FilesMatch>

    DocumentRoot $ADMINNEODIR

<Directory $ADMINNEODIR>
    <IfModule mod_dir.c>
        DirectoryIndex adminneo.php
    </IfModule>
    AllowOverride All

    # Only allow connections from localhost:
    Require ip $GATEWAY/24
</Directory>

### LOCATION OF CERT FILES ###
    SSLCertificateFile /etc/ssl/certs/ssl-cert-snakeoil.pem
    SSLCertificateKeyFile /etc/ssl/private/ssl-cert-snakeoil.key

</VirtualHost>
ADMINNEO_CREATE

# Enable config
check_command a2ensite adminneo.conf

if ! restart_webserver
then
    a2dissite adminneo.conf
    check_command restart_webserver
    msg_box "Apache2 could not restart with the new settings, so they were switched off again...
The script will exit."
    exit 1
else
    # Allow local access:
    check_command sed -i "s|local   all             postgres                                peer|local   all             postgres                                md5|g" /etc/postgresql/*/main/pg_hba.conf
    check_command restart_webserver

    msg_box "AdminNeo was successfully installed and can be reached here:
https://$ADDRESS:9443

You can download more plugins and get more information here: 
https://www.adminneo.org

Your PostgreSQL connection information can be found in $NCPATH/config/config.php.
These are the current values:

$(grep dbhost $NCPATH/config/config.php)
$(grep dbuser $NCPATH/config/config.php)
$(grep dbpassword $NCPATH/config/config.php)
$(grep dbname $NCPATH/config/config.php)

In case you try to access AdminNeo and get 'Forbidden' you need to change the IP in:
$ADMINNEO_CONF"
fi
