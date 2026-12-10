#!/bin/sh

# Using positional parameters
# First parameter is the MUP command to run. Either "DEPLOY", "SETUP", or "RESTART"
# Second parameter is the meteor deploy path
# Third parameter is the node package manager to use. Either "NPM" or "YARN"
# Fourth parameter is the absolute path of the repository
# fifth parameter is the folder that contains the package.json for the Meteor app. Defaults to the current directory.
# sixth parameter is a string of the name of the server for the action to target. Example: two
# seventh parameter is the mup version to install from npm. Example: 1.5.11. Defaults to "latest".
mode=$1;
meteor_deploy_path=$2;
node_package_manager=$3
repository_path=$4
project_path=$5
server=$6
mup_version=${7:-latest}

echo "Running MUP GitHub action..."

# Check mode
if [ "${mode}" != "DEPLOY" ] && [ "${mode}" != "SETUP" ] && [ "${mode}" != "RESTART" ]; then
	echo "Invalid mode passed! Expected 'DEPLOY', 'SETUP', or 'RESTART' but received '${mode}'"
	exit 1
fi

# Check meteor deploy path
if [ "${meteor_deploy_path}" = "" ]; then
	echo "Invalid meteor deploy path passed!"
	exit 1
fi

# Check node package manager
if [ "${node_package_manager}" != "NPM" ] && [ "${node_package_manager}" != "YARN" ]; then
	echo "Invalid node package manager passed! Expected 'NPM' or 'YARN' but received '${node_package_manager}'"
	exit 1
fi

# Check repository path
if [ "${repository_path}" = "" ]; then
	echo "Invalid repository path passed!"
	exit 1
fi

# Check mup version. Only allow a version starting with a digit (e.g. 1.5.11, 1.5.x, 1.6.0-beta.5) or a
# letters-only npm dist-tag (e.g. latest, next). This keeps npm from reading the value as a local path
# (e.g. "." or "..") or a flag. It does NOT guard against shell injection: GitHub substitutes inputs into
# the action.yml `run:` line before this script runs.
case "${mup_version}" in
	[0-9]*[!0-9A-Za-z.-]*) mup_version_valid=false ;;
	[0-9]*) mup_version_valid=true ;;
	*[!A-Za-z]*) mup_version_valid=false ;;
	*) mup_version_valid=true ;;
esac
if [ "${mup_version_valid}" != "true" ]; then
	echo "Invalid mup version passed! Expected a version like '1.5.11' or a dist-tag like 'latest' but received '${mup_version}'"
	exit 1
fi

servers_option=""

if [ "${server}" != "" ]; then
    servers_option="--servers ${server}"
fi

# Go to the root level
cd ~/

export METEOR_ALLOW_SUPERUSER=true

# Install meteor
# RESTART doesn't build the app, so it doesn't need Meteor. Skipping the install keeps
# a restart from replacing the Meteor version that deploys depend on.
if [ "${mode}" = "RESTART" ]; then
	echo "Skipping Meteor install for RESTART"
else
	# Install the Meteor release the project pins in .meteor/release, not the latest
	meteor_release_file="${repository_path}/${project_path}/.meteor/release"
	meteor_release=$(sed -n 's/^METEOR@//p' "${meteor_release_file}" 2>/dev/null | tr -d '[:space:]')

	if [ "${meteor_release}" = "" ]; then
		echo "ERROR: No Meteor release found in ${meteor_release_file}. Check the project_path input."
		exit 1
	fi

	echo "Installing Meteor ${meteor_release} (from ${meteor_release_file})..."
	meteor_installer=$(curl -fsSL "https://install.meteor.com/?release=${meteor_release}")
	if [ $? -ne 0 ] || [ "${meteor_installer}" = "" ]; then
		echo "ERROR: Could not download the Meteor ${meteor_release} installer."
		exit 1
	fi
	if ! printf '%s\n' "${meteor_installer}" | sh; then
		echo "ERROR: Meteor ${meteor_release} install failed."
		exit 1
	fi

	# Make sure the installed Meteor actually runs on this machine and is the pinned version
	installed_version=$("$HOME/.meteor/meteor" --version 2>&1)
	if ! printf '%s\n' "${installed_version}" | grep -Fqx "Meteor ${meteor_release}"; then
		echo "ERROR: Expected 'Meteor ${meteor_release}' after install but got:"
		echo "${installed_version}"
		exit 1
	fi
	echo "Meteor ${meteor_release} installed and verified."
fi

# Go to the project
cd $repository_path
cd $project_path

# Install dependenices
echo "Installing dependencies..."
if [ "${node_package_manager}" = "NPM" ]; then
	npm ci
elif [ "${node_package_manager}" = "YARN" ]; then
	yarn install --frozen-lockfile
fi

# Install mup
# Defaults to the latest mup. Projects can pin a version with the mup_version input, e.g. when a newer
# mup changes something their servers can't handle (like a Docker image they can't pull).
echo "Installing MUP ${mup_version}..."
if ! sudo npm install -g "mup@${mup_version}"; then
	echo "ERROR: mup ${mup_version} install failed."
	exit 1
fi

# `sudo npm install -g` installs into root's npm prefix, but `mup` below is resolved from this user's PATH
# (e.g. a setup-node install). Make sure the mup that will run is the one requested, or the pin silently
# does nothing.
installed_mup_version=$(mup --version 2>/dev/null | head -n 1 | tr -d '[:space:]')
if printf '%s\n' "${mup_version}" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$'; then
	if [ "${installed_mup_version}" != "${mup_version}" ]; then
		echo "ERROR: Expected mup ${mup_version} but '$(command -v mup)' reports '${installed_mup_version}'."
		echo "The mup on PATH is not the one 'sudo npm install -g' installed."
		exit 1
	fi
	echo "mup ${mup_version} installed and verified."
else
	echo "Using mup ${installed_mup_version} (requested '${mup_version}')."
fi

# Go back to the project root
cd $repository_path

# cd into meteor deploy directory
cd $meteor_deploy_path

# Running specified command
if [ "${mode}" = "DEPLOY" ]; then
	echo "Deploying using config from ${meteor_deploy_path}..."
	mup deploy --verbose $servers_option
elif [ "${mode}" = "SETUP" ]; then
	echo "Setting up using config from ${meteor_deploy_path}..."
	mup setup --verbose $servers_option
elif [ "${mode}" = "RESTART" ]; then
	echo "Restarting..."
	mup restart $servers_option
fi