#!/bin/bash

# MyTV Stop Script
echo "Stopping MyTV Server on port 3000..."

# Find PID on port 3000 and kill it
PID=$(lsof -ti:3000)

if [ -z "$PID" ]; then
    echo "(!) No process found running on port 3000."
else
    kill $PID
    echo "Stopped process $PID"
fi
