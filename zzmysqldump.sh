#!/usr/bin/env bash

## bash-fx
if [ -z $(command -v curl) ]; then sudo apt update && sudo apt install curl -y; fi
if [ -f "/usr/local/turbolab.it/bash-fx/bash-fx.sh" ]; then
  source "/usr/local/turbolab.it/bash-fx/bash-fx.sh"
else
  source <(curl -s https://raw.githubusercontent.com/TurboLabIt/bash-fx/main/bash-fx.sh)
fi
## bash-fx is ready

fxHeader "📦 zzmysqldump"

fxConfigLoader "$1"


fxTitle "🔌 Connecting..."
if [ ! -z "$MYSQL_PASSWORD" ]; then
  MYSQL_PASSWORD_HIDDEN="${MYSQL_PASSWORD:0:2}**...**${MYSQL_PASSWORD: -2}"
fi  
    
echo "👤 User: ##${MYSQL_USER}##"
echo "🔑 Pass: ##${MYSQL_PASSWORD_HIDDEN}##"
echo "🖥️ Host: ##${MYSQL_HOST}##"
echo ""

DATABASES=$(mysql -N -u "${MYSQL_USER}" -p"${MYSQL_PASSWORD}" -h "${MYSQL_HOST}" -e 'show databases')
if [ $? -eq 0 ]; then
  fxMessage "$DATABASES"
else
  fxCatastrophicError "Database connection failed"
fi


fxTitle "📂 Creating the backup directory..."
MYSQL_BACKUP_DIR="${MYSQL_BACKUP_DIR%/}/"
fxInfo "The backup directory is ##${MYSQL_BACKUP_DIR}##"
mkdir -p "${MYSQL_BACKUP_DIR}"
touch "${MYSQL_BACKUP_DIR}⚠️ WARNING! This folder is auto-cleaned periodically!"


fxTitle "🚫 Applying exclude filter..."
if [ ! -z "$MYSQL_DB_EXCLUDE" ]; then

  DATABASES=$(echo "$DATABASES" | egrep -vx "$MYSQL_DB_EXCLUDE")
  fxMessage "$DATABASES"
  
else

  fxInfo "No exclude filter defined. I'm going to backup every database"
fi


fxTitle "💚 Applying include filter.."
if [ ! -z "$MYSQL_DB_INCLUDE" ]; then

  DATABASES=$(echo "$DATABASES" | egrep -x "$MYSQL_DB_INCLUDE")
  fxMessage "$DATABASES"

else

  fxInfo "No include filter defined."
fi


## Set and clean the 7zip log for non-blocking mode
fxTitle "💨 Check if 7-Zip should run in non-blocking mode..."
if [ "${SEVENZIP_NON_BLOCKING}" = 1 ]; then

  fxMessage "7-Zip NON-BLOCKING mode enabled"
  SEVENZIP_NON_BLOCKING_LOGFILE_SUFFIX=_background_7zipping.log
  ## remove leftovers
  rm -f "${MYSQL_BACKUP_DIR}"*${SEVENZIP_NON_BLOCKING_LOGFILE_SUFFIX}

else

  fxInfo "7-Zip will run is blocking mode"
fi


fxTitle "🔫 Include/exclude triggers..."
if [ "${MYSQLDUMP_SKIP_TRIGGERS}" = 1 ]; then
  
  fxWarning "Triggers skipping is enabled. Your dump WON'T contain any trigger"
  MYSQLDUMP_SKIP_TRIGGERS_CLI_OPTION="--skip-triggers"
  
else

  fxOK "Triggers will be included in your dump"
fi


## Iterate over DBs
FAILED_DATABASES=
for DATABASE in $DATABASES; do

  DOWEEK="$(date +'%u')"

  ## Dump filename
  DUMPFILE_FULLPATH=${MYSQL_BACKUP_DIR}${HOSTNAME}_${DATABASE}_${DOWEEK}.sql
  
  ## MySQL 8+ refuses to drop "mysql": with DROP DATABASE in the dump, the import stops with ERROR 3552 (#6)
  MYSQLDUMP_SYSTEM_DB_CLI_OPTIONS=
  if [ "$DATABASE" = "mysql" ]; then
    MYSQLDUMP_SYSTEM_DB_CLI_OPTIONS="--skip-add-drop-database --flush-privileges"
  fi

  fxTitle "📦 mysqldumping ##${DATABASE}##"
  fxMessage "$DUMPFILE_FULLPATH"
  mysqldump \
    -u "$MYSQL_USER" -p"$MYSQL_PASSWORD" -h "$MYSQL_HOST" \
    $MYSQLDUMP_OPTIONS $MYSQLDUMP_SKIP_TRIGGERS_CLI_OPTION $MYSQLDUMP_SYSTEM_DB_CLI_OPTIONS \
    --databases "$DATABASE" > "$DUMPFILE_FULLPATH"

  ## The next databases must be dumped anyway, so the exit is after the loop (#4)
  if [ $? -eq 0 ]; then

    rm -f "${DUMPFILE_FULLPATH%.sql}_FAILED.sql"*

  else

    fxCatastrophicError "mysqldump of ##${DATABASE}## failed" no-exit
    FAILED_DATABASES="${FAILED_DATABASES} ${DATABASE}"

    ## Kept aside, it doesn't replace the last good dump: with --force, just one broken view could be missing from it
    mv "$DUMPFILE_FULLPATH" "${DUMPFILE_FULLPATH%.sql}_FAILED.sql"
    DUMPFILE_FULLPATH=${DUMPFILE_FULLPATH%.sql}_FAILED.sql
    fxInfo "What was exported goes to ##${DUMPFILE_FULLPATH}.7z##. The previous dumps are not touched"
  fi

  fxTitle "🧪 Optimizing the exported file..."
  ## autocommit optimization - header (first match only: the same text can be in the data or in a stored procedure too)
  NO_AUTOCOMMIT_TEXT="SET @OLD_AUTOCOMMIT=@@AUTOCOMMIT, AUTOCOMMIT=0;"
  sed -i "0,/^-- Server version.*/ s//&\n${NO_AUTOCOMMIT_TEXT}/" "$DUMPFILE_FULLPATH"
  ## autocommit optimization - footer
  echo "COMMIT;" >> "$DUMPFILE_FULLPATH"
  echo "SET AUTOCOMMIT=@OLD_AUTOCOMMIT;" >> "$DUMPFILE_FULLPATH"

  fxTitle "🗜 7-zipping ##${DATABASE}##"
  rm -f "${DUMPFILE_FULLPATH}.7z"

  if [ ${SEVENZIP_NON_BLOCKING} == 1 ]; then
    bash "${SCRIPT_DIR}7zip-log-to-file.sh" "${SEVENZIP_COMPRESS_OPTIONS}" "${DUMPFILE_FULLPATH}.7z" "${DUMPFILE_FULLPATH}" "${DUMPFILE_FULLPATH}${SEVENZIP_NON_BLOCKING_LOGFILE_SUFFIX}" &
  else
    7za a ${SEVENZIP_COMPRESS_OPTIONS} "${DUMPFILE_FULLPATH}.7z" "${DUMPFILE_FULLPATH}"
  fi
  
done


## Before the retention: nothing gets deleted until every dump works
if [ ! -z "$FAILED_DATABASES" ]; then
  fxCatastrophicError "mysqldump failed! Databases without a good dump today:${FAILED_DATABASES}"
fi


fxTitle "Deleting old files..."
if [ -z "$1" ]; then

  fxMessage "Current retention: ##${RETENTION_DAYS}## day(s)"
  find "${MYSQL_BACKUP_DIR}" -type f -mtime +${RETENTION_DAYS} \( -name "*.sql.7z" -o -name "*.sql" -o -name "*.log" \)
  find "${MYSQL_BACKUP_DIR}" -type f -mtime +${RETENTION_DAYS} \( -name "*.sql.7z" -o -name "*.sql" -o -name "*.log" \) -delete
  
else

  fxInfo "Skipping when running with a profile"
fi


fxTitle "Backup file list"
ls -latrh "${MYSQL_BACKUP_DIR}"


fxEndFooter
