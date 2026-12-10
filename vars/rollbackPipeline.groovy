// Puts staging or production back on an image it ran before. Called from
// an application's Jenkinsfile.rollback:
//
//   @Library('ci-platform') _
//   rollbackPipeline(image: 'labtracker')
//
// The job that runs it is defined in jenkins/jobs/, with two parameters:
//
//   ENVIRONMENT  prod or staging
//   IMAGE        the image to go back to, by digest. Each run of the
//                main pipeline shows the digest it published.
//
// Nothing is built here. The image is one the pipeline already checked,
// scanned and published, and the application's scripts/deploy.sh starts
// it and checks it, exactly as a deploy does.

def call(Map config = [:]) {
    if (!(config.image ==~ /[a-z0-9][a-z0-9_-]{0,40}/)) {
        error 'rollbackPipeline needs image: a short name in lower case, such as labtracker.'
    }

    pipeline {
        agent { label 'docker' }

        options {
            skipDefaultCheckout()
            timeout(time: 10, unit: 'MINUTES')
            timestamps()
        }

        stages {
            stage('Roll back') {
                steps {
                    script {
                        // Only this application's own images, from this
                        // registry, and only by digest.
                        def wanted = "${env.REGISTRY}/${config.image}@sha256:"
                        def image = params.IMAGE ?: ''
                        if (!image.startsWith(wanted) || !(image.substring(wanted.length()) ==~ /[0-9a-f]{64}/)) {
                            error "IMAGE must be ${wanted} followed by the 64 characters of a digest."
                        }
                        currentBuild.description = "${params.ENVIRONMENT}: ${params.IMAGE}"
                    }
                    checkout scm
                    // The same lock a deploy takes, so the two never overlap.
                    lock("${config.image}-${params.ENVIRONMENT}") {
                        withCredentials([usernamePassword(credentialsId: 'registry-ci',
                                usernameVariable: 'REGISTRY_USER', passwordVariable: 'REGISTRY_PASSWORD')]) {
                            // ENVIRONMENT and IMAGE reach the shell as
                            // variables, never as part of the script.
                            sh '''
                                export DOCKER_CONFIG="$WORKSPACE@tmp/docker-config"
                                mkdir -p "$DOCKER_CONFIG"
                                trap 'rm -rf "$DOCKER_CONFIG"' EXIT
                                printf '%s' "$REGISTRY_PASSWORD" \
                                    | docker login --username "$REGISTRY_USER" --password-stdin "$REGISTRY"
                                scripts/deploy.sh --back-on-failure "$ENVIRONMENT" "$IMAGE"
                            '''
                        }
                    }
                }
            }
        }
    }
}
