# The Jenkins controller. Everything it needs is baked in or read from
# casc/jenkins.yaml at startup, so there is nothing to click through.
FROM jenkins/jenkins:2.580.3-lts-jdk21

# Skip the setup wizard, and read the configuration from the image, not
# from the data volume. A wiped volume comes back the same.
ENV JAVA_OPTS="-Djenkins.install.runSetupWizard=false" \
    CASC_JENKINS_CONFIG=/usr/share/jenkins/casc

# Every plugin, dependencies included, at a pinned version.
COPY plugins.lock.txt /usr/share/jenkins/ref/plugins.lock.txt
RUN jenkins-plugin-cli --latest false \
    --plugin-file /usr/share/jenkins/ref/plugins.lock.txt

COPY casc/ /usr/share/jenkins/casc/
COPY jobs/ /usr/share/jenkins/jobs/
