// One job per branch of labtracker that has a Jenkinsfile.
//
// A Jenkins on a laptop can't receive GitHub webhooks, so it looks for
// new branches and commits every five minutes instead.
def repoUrl = System.getenv('LABTRACKER_REPO_URL') ?: 'https://github.com/omkar/labtracker.git'

multibranchPipelineJob('labtracker') {
    displayName('labtracker')
    description('Checks, builds and delivers labtracker. Defined in ci-platform, jenkins/jobs/labtracker.groovy.')

    branchSources {
        git {
            // A fixed id, so Jenkins keeps each branch's history when
            // this job is created again.
            id('labtracker-git')
            remote(repoUrl)
        }
    }

    factory {
        workflowBranchProjectFactory {
            scriptPath('Jenkinsfile')
        }
    }

    triggers {
        periodicFolderTrigger {
            interval('5m')
        }
    }

    // Jobs for deleted branches go, with their last runs kept a while.
    orphanedItemStrategy {
        discardOldItems {
            numToKeep(10)
        }
    }
}

// Puts staging or production back on an image it ran before. The steps
// are in labtracker's Jenkinsfile.rollback, read from main. Only an
// administrator can start it: see the roles in casc/jenkins.yaml.
pipelineJob('labtracker-rollback') {
    displayName('labtracker rollback')
    description('Puts staging or production back on an earlier image, named by its digest. Defined in ci-platform, jenkins/jobs/labtracker.groovy.')

    parameters {
        choiceParam('ENVIRONMENT', ['prod', 'staging'], 'Which one to put back.')
        stringParam('IMAGE', '', 'The image to go back to, by digest: REGISTRY/labtracker@sha256:... Each run of labtracker on main shows the digest it published.')
    }

    definition {
        cpsScm {
            scm {
                git {
                    remote {
                        url(repoUrl)
                    }
                    branch('main')
                }
            }
            scriptPath('Jenkinsfile.rollback')
            lightweight()
        }
    }

    logRotator {
        numToKeep(20)
    }
}
