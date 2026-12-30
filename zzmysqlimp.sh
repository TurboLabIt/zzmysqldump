#!/usr/bin/env bash

## bash-fx
if [ -z $(command -v curl) ]; then sudo apt update && sudo apt install curl -y; fi
if [ -f "/usr/local/turbolab.it/bash-fx/bash-fx.sh" ]; then
  source "/usr/local/turbolab.it/bash-fx/bash-fx.sh"
else
  source <(curl -s https://raw.githubusercontent.com/TurboLabIt/bash-fx/main/bash-fx.sh)
fi
## bash-fx is ready

fxHeader "↖ zzmysqlimp"

fxConfigLoader


## Checking input file
DUMP_FULLPATH=$(readlink -f "$1")
if [ -z "$DUMP_FULLPATH" ] || [ ! -f "$DUMP_FULLPATH" ]; then

  fxCatastrophicError "Dump to import not found!
  🕳 $DUMP_FULLPATH
  "
fi


fxTitle "Extracting..."
DUMP_DIR=$(dirname "$DUMP_FULLPATH")/
DUMPFILE_FULLPATH=${DUMP_FULLPATH%.7z}

echo "Directory:    ##${DUMP_DIR}##"
echo "Filename:     ##${DUMPFILE_FULLPATH}##"

if [ ! -f "$DUMPFILE_FULLPATH" ] || [ "$(find "$DUMPFILE_FULLPATH" -mmin +3600)" ]; then
  7za e "${1}" -o"${DUMP_DIR}" -y
else
  fxInfo "The extracted file exists and was created today. Skipping the un-7zipping!"
fi

fxTitle "Listing..."
ls -lh "${DUMP_DIR}" | grep $(basename ${DUMPFILE_FULLPATH})


fxTitle "Changing database name..."

function sedReplace()
{
  sed -i "s|${REPLACE_REGEX}|${REPLACE_WITH_TEXT}|g" "${DUMPFILE_FULLPATH}" --regexp-extended
  fxOK "Done"
}

if [ ! -z "$2" ]; then

  fxInfo "OK, the new database name will be #$2#"
  echo ""
  
  REPLACE_REGEX='^-- Current Database: `.+`'
  REPLACE_WITH_TEXT="-- Database renamed to ##$2## with https://github.com/TurboLabIt/zzmysqldump"
  sed -i "s|${REPLACE_REGEX}|&\n${REPLACE_WITH_TEXT}|g" "${DUMPFILE_FULLPATH}" --regexp-extended
  fxOK "Note added"
  
  REPLACE_REGEX='^/\*!40000 DROP DATABASE IF EXISTS `.+`\*/;'
  REPLACE_WITH_TEXT="/\\*!40000 DROP DATABASE IF EXISTS \`$2\`\\*/;"  
  sedReplace "$REPLACE_REGEX" "$REPLACE_WITH_TEXT"
  
  REPLACE_REGEX='^CREATE DATABASE /\*!32312 IF NOT EXISTS\*/ `.+`'
  REPLACE_WITH_TEXT="CREATE DATABASE /\\*!32312 IF NOT EXISTS\\*/ \`$2\`"  
  sedReplace "$REPLACE_REGEX" "$REPLACE_WITH_TEXT"
  
  REPLACE_REGEX='^USE `.+`;'
  REPLACE_WITH_TEXT="USE \`$2\`;"  
  sedReplace "$REPLACE_REGEX" "$REPLACE_WITH_TEXT"

else

  fxInfo "New database name not provided. Using the same name provided by the dump"
fi


## "mysql" can't be dropped, so its tables that are not in the dump survive the import (#6). Empty if the dump doesn't contain "mysql"
MYSQL_DB_DUMP_TABLES=$(LC_ALL=C grep -aoE '^(USE|CREATE TABLE( IF NOT EXISTS)?) `[^`]+`' "$DUMPFILE_FULLPATH" |
  awk -F'`' '/^USE/ { IS_MYSQL_DB = ($2 == "mysql"); next } IS_MYSQL_DB { print $2 }')

if [ ! -z "$MYSQL_DB_DUMP_TABLES" ]; then

  ## Before the import: the dump can change the password of MYSQL_USER. mysqldump never exports the innodb_*_stats system tables
  MYSQL_DB_EXTRA_TABLES=$(mysql -N -u "$MYSQL_USER" -p"$MYSQL_PASSWORD" -h "$MYSQL_HOST" -e "
    SELECT table_name FROM information_schema.tables
    WHERE table_schema = 'mysql' AND table_type = 'BASE TABLE' AND table_name NOT IN ('innodb_index_stats', 'innodb_table_stats')
    ORDER BY table_name" | grep -vxF "$MYSQL_DB_DUMP_TABLES")
fi


fxTitle "Importing the extracted dump..."
mysql -u "$MYSQL_USER" -p"$MYSQL_PASSWORD" -h "$MYSQL_HOST" < "$DUMPFILE_FULLPATH"

if [ $? -eq 0 ] && [ ! -z "$MYSQL_DB_EXTRA_TABLES" ]; then

  fxTitle "Tables of the ##mysql## database that are not in the dump..."
  fxWarning "The import left these tables untouched:"
  fxMessage "$MYSQL_DB_EXTRA_TABLES"
  fxInfo "They may belong to a plugin or to a newer MySQL version. If you are sure that you don't need one, drop it yourself: DROP TABLE mysql.table_name;"
fi


fxEndFooter
