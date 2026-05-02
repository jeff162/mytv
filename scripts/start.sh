#!/bin/bash

# MyTV Start Script for Linux/MacOS
# Ensure you have Node.js and npm installed.

echo "Starting MyTV Server..."

# Check if node_modules exists
if [ ! -d "node_modules" ]; then
    echo "Installing dependencies..."
    npm install
fi

# Build the frontend if 'dist' is missing
if [ ! -d "dist" ]; then
    echo "Building frontend..."
    npm run build
fi

# Run the server
# Using --host to ensure it binds to 0.0.0.0 if configured in package.json
# But our server.ts already binds to 0.0.0.0
NODE_ENV=production npm start
