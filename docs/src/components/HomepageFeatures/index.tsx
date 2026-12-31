import type {ReactNode} from 'react';
import clsx from 'clsx';
import Heading from '@theme/Heading';
import styles from './styles.module.css';

type FeatureItem = {
  title: string;
  Svg: React.ComponentType<React.ComponentProps<'svg'>>;
  description: ReactNode;
};

const FeatureList: FeatureItem[] = [
  {
    title: 'Feature rich editor',
    Svg: require('@site/static/img/editor.svg').default,
    description: (
      <>
        Roxum provides a feature rich editor with <a style={{color: "#0087d0", fontWeight: "bold"}} href="https://microsoft.github.io/language-server-protocol/" >LSP</a> support and other IDE features.
      </>
    ),
  },
  {
    title: 'Built in alpine linux shell',
    Svg: require('@site/static/img/Tux.svg').default,
    description: (
      <>
        Roxum is shipped with a built in Alpine Linux backend instead of relying on prepacked tools.
      </>
    ),
  },
  {
    title: 'Git and Github',
    Svg: require('@site/static/img/Git.svg').default,
    description: (
      <>
        Built in Git and Github integration with git graph for seamless development.
      </>
    ),
  },
];

function Feature({title, Svg, description}: FeatureItem) {
  return (
    <div className={clsx('col col--4')}>
      <div className="text--center">
        <Svg style={{width: 80, height: 80}} className={styles.featureSvg} role="img" />
      </div>
      <div className="text--center padding-horiz--md">
        <Heading as="h3">{title}</Heading>
        <p>{description}</p>
      </div>
    </div>
  );
}

export default function HomepageFeatures(): ReactNode {
  return (
    <section className={styles.features}>
      <div className="container">
        <div className="row">
          {FeatureList.map((props, idx) => (
            <Feature key={idx} {...props} />
          ))}
        </div>
      </div>
    </section>
  );
}
